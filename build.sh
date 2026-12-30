#!/usr/bin/env bash
set -euo pipefail

die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $(dpkg --print-architecture) == amd64 ]] || die "Use an amd64 Ubuntu build host."
version=6.8.0-155.155
package=linux-source-6.8.0
sha=b580f0485d883b864f5d0f4e791d0ec6e2ba8bec626b3b406589c92f1309b2d9
work=$(realpath -m "${BUILD_DIR:-$HOME/ubuntu-kernel-build-output}")
[[ $work != *[[:space:]]* ]] || die "Use a BUILD_DIR without whitespace for Kbuild."
src=$work/src
out=$work/obj
jobs=${JOBS:-4}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer."
mkdir -p "$work/downloads" "$out"
exec 9>"$work/.build.lock"
flock -n 9 || die "Another build is using $work."

# Only unpack the pinned Ubuntu source. Leave any unrelated source tree alone.
if [[ ! -f $src/.source-$sha ]]; then
    [[ ! -e $src ]] || die "Unrecognized source tree at $src. Choose a new BUILD_DIR."
    deb=${SOURCE_DEB:-$work/downloads/${package}_${version}_all.deb}
    if [[ -z ${SOURCE_DEB:-} && ! -s $deb ]]; then
        (cd "$work/downloads" && apt-get download "$package=$version") ||
            die "The pinned package is unavailable. Supply its path with SOURCE_DEB."
    fi
    [[ -f $deb ]] || die "Missing source package at $deb."
    digest=$(sha256sum < "$deb")
    [[ ${digest%% *} == "$sha" ]] || die "Wrong source package SHA-256."
    staging=$(mktemp -d "$work/extract.XXXXXXXX")
    dpkg-deb -x "$deb" "$staging/pkg"
    archives=("$staging/pkg/usr/src/$package/$package.tar."*)
    [[ ${#archives[@]} == 1 && -f ${archives[0]} ]] || die "Missing kernel source tarball."
    mkdir "$staging/src"
    tar -xf "${archives[0]}" --strip-components=1 -C "$staging/src"
    touch "$staging/src/.source-$sha"
    mv -T "$staging/src" "$src"
    # The package's compressed source is redundant after successful extraction.
    rm -f -- "${archives[0]}"
fi

# A local libelf-dev package can supply the headers on an unprivileged host.
if [[ -n ${LIBELF_DEB:-} ]]; then
    [[ $(dpkg-deb -f "$LIBELF_DEB" Package) == libelf-dev &&
       $(dpkg-deb -f "$LIBELF_DEB" Architecture) == amd64 ]] || die "Expected amd64 libelf-dev."
    tools=$work/libelf
    dpkg-deb -x "$LIBELF_DEB" "$tools"
    libdir=$tools/usr/lib/$(gcc -print-multiarch)
    runtime=$(gcc -print-file-name=libelf.so.1)
    [[ -f $runtime ]] || die "The host needs libelf.so.1."
    ln -sfn "$(realpath "$runtime")" "$libdir/libelf.so.1"
    export C_INCLUDE_PATH="$tools/usr/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
    export LIBRARY_PATH="$libdir${LIBRARY_PATH:+:$LIBRARY_PATH}"
    export PKG_CONFIG_PATH="$libdir/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
fi
export KBUILD_BUILD_USER=builder KBUILD_BUILD_HOST=qemu
export KBUILD_BUILD_TIMESTAMP="$(LC_ALL=C date -u -R -r "$src/Makefile")"
export KBUILD_BUILD_VERSION=1

build=(make -C "$src" O="$out" ARCH=x86_64)
config=(bash "$src/scripts/config" --file "$out/.config")
"${build[@]}" allnoconfig
# Enable the QEMU PC's serial console, clock sources and interrupt controller
# alongside the interfaces needed by a Linux userspace in a gzip initramfs.
symbols=(
    64BIT SMP X86_LOCAL_APIC X86_IO_APIC X86_TSC HPET_TIMER HPET
    HYPERVISOR_GUEST PARAVIRT KVM_GUEST PARAVIRT_CLOCK
    ACPI PCI PCI_MSI PNP PNPACPI
    PRINTK TTY SERIAL_8250 SERIAL_8250_CONSOLE UNIX98_PTYS
    BLK_DEV_INITRD RD_GZIP BINFMT_ELF BINFMT_SCRIPT
    DEVTMPFS DEVTMPFS_MOUNT PROC_FS SYSCTL PROC_SYSCTL SYSFS TMPFS SHMEM
    MULTIUSER SYSVIPC NET UNIX POSIX_MQUEUE
    POSIX_TIMERS HIGH_RES_TIMERS NO_HZ_IDLE FUTEX EPOLL TIMERFD
    SIGNALFD EVENTFD FHANDLE INOTIFY_USER ADVISE_SYSCALLS
    RTC_CLASS RTC_DRV_CMOS RTC_INTF_DEV RTC_INTF_SYSFS
    IKCONFIG IKCONFIG_PROC MAGIC_SYSRQ
)
args=(--disable HZ_PERIODIC)
case ${PORT_IO:-0} in
    0) ;;
    1) symbols+=(X86_IOPL_IOPERM) ;;
    *) die "PORT_IO must be 0 or 1." ;;
esac
for symbol in "${symbols[@]}"; do args+=(--enable "$symbol"); done
"${config[@]}" "${args[@]}" --set-val NR_CPUS 8 --enable KERNEL_GZIP \
    --set-str LOCALVERSION "-timerlab" --disable LOCALVERSION_AUTO
"${build[@]}" olddefconfig
# Check the resolved configuration after Kconfig applies dependency rules.
for symbol in 64BIT SERIAL_8250_CONSOLE BLK_DEV_INITRD RD_GZIP BINFMT_ELF BINFMT_SCRIPT \
              PROC_FS PROC_SYSCTL SYSFS DEVTMPFS TMPFS POSIX_TIMERS POSIX_MQUEUE HIGH_RES_TIMERS RTC_DRV_CMOS \
              NO_HZ_IDLE KVM_GUEST PARAVIRT_CLOCK PREEMPT_NONE IKCONFIG_PROC; do
    grep -Fxq "CONFIG_$symbol=y" "$out/.config" || {
        echo "Kernel configuration missing CONFIG_$symbol=y" >&2
        exit 1
    }
done
grep -Fxq 'CONFIG_HZ=250' "$out/.config" || die "Unexpected tick rate."
if [[ ${PORT_IO:-0} == 1 ]]; then
    grep -Fxq 'CONFIG_X86_IOPL_IOPERM=y' "$out/.config" || die "Guest port I/O support missing."
fi
grep -Fxq '# CONFIG_PM is not set' "$out/.config" || die "Unexpected power management configuration."
"${build[@]}" -j"$jobs" bzImage
install -m 0644 "$out/arch/x86/boot/bzImage" "$work/bzImage"
install -m 0644 "$out/.config" "$work/kernel.config"
install -m 0644 "$out/include/config/kernel.release" "$work/kernel.release"
(cd "$work" && sha256sum bzImage kernel.config kernel.release > SHA256SUMS)
printf 'Built %s (%s)\n' "$work/bzImage" "$(cat "$work/kernel.release")"
