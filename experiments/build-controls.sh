#!/usr/bin/env bash
# Explicit opt-in. All edits stay in a new, dedicated guest source tree.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$HOME/timerlab-build.XXXXXXXX")
echo "Experimental guest output: $work"
export JOBS=${JOBS:-4}
PORT_IO=1 BUILD_DIR="$work" bash "$repo/build.sh"
cd "$work"
cp bzImage control
src=$work/src
export KBUILD_BUILD_USER=builder KBUILD_BUILD_HOST=qemu KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="$(LC_ALL=C date -u -R -r "$src/Makefile")"
build=(make -C "$src" O="$work/obj" ARCH=x86_64)
variant() {
    local name=$1 required=$2
    shift 2
    cp kernel.config obj/.config
    bash "$src/scripts/config" --file obj/.config "$@"
    "${build[@]}" olddefconfig
    grep -Fxq "CONFIG_$required=y" obj/.config
    grep -Fxq CONFIG_X86_IOPL_IOPERM=y obj/.config
    grep -Fxq CONFIG_HZ=250 obj/.config
    "${build[@]}" -j"$JOBS" bzImage
    cp obj/arch/x86/boot/bzImage "$name"
    cp obj/.config "$name.config"
}

file=$src/kernel/time/posix-timers.c
cp "$file" original.c
restore_timer() {
    cp original.c "$file"
    touch "$file"
}
trap restore_timer EXIT
patch --batch --fuzz=0 -d "$src" -p1 < "$repo/experiments/oneshot-delay.patch"
"${build[@]}" -j"$JOBS" bzImage
cmp obj/.config kernel.config
cp obj/arch/x86/boot/bzImage delay
restore_timer
trap - EXIT
variant full NO_HZ_FULL -d NO_HZ_IDLE -e NO_HZ_FULL -e NO_HZ
variant pm PM -e PM
sha256sum control full pm delay kernel.config full.config pm.config > CONTROL-SHA256SUMS
echo "Guest-only images in $work"
cat CONTROL-SHA256SUMS
