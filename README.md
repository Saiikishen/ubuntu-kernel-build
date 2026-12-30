# Ubuntu kernel build for QEMU

Build a small x86-64 guest kernel from Ubuntu's `linux-source-6.8.0` package and verify that it boots in QEMU. The build starts from `allnoconfig`, enables the interfaces needed for a diskless guest and checks the configuration that Kconfig actually resolved. It writes a `bzImage` without installing a kernel on the host.

The [recorded build](results/) produced a **3,212,288-byte image**. A static C program booted as PID 1, mounted `devtmpfs` and confirmed that it could run on both virtual CPUs.

```text
BOOT_OK Linux 6.8.12-timerlab x86_64 pid=1 cpus=2
```

The [timer experiments](#timer-experiments) add four guest images for testing the same workload under controlled changes. In the most direct check, a 60 ms change to POSIX timer expiry produced a **60.002 ms median increase** in the time measured by [TimerLab](https://github.com/Saiikishen/ubuntu-kernel-timers/tree/main/results/clock-review).

## Build

Use Ubuntu amd64 with a Linux filesystem for the output. The reference host used Ubuntu 24.04 under WSL2. Install any missing prerequisites once.

```bash
sudo apt-get install build-essential bc bison flex binutils libelf-dev libssl-dev \
    bzip2 cpio gzip qemu-system-x86
```

From this checkout, run as a normal user.

```bash
JOBS=8 bash build.sh
bash smoke-test.sh
```

The default output directory is `~/ubuntu-kernel-build-output`. The build downloads the pinned source package using APT, verifies its SHA-256 before extraction and caches the source and object trees for later builds. It does not install the package, modify the bootloader or require KVM. Use a new output directory for a clean build.

| File | Purpose |
| --- | --- |
| `bzImage` | Bootable guest kernel for QEMU's `-kernel` option |
| `kernel.config` | Final kernel configuration after resolving Kconfig dependencies |
| `kernel.release` | Release string reported by the build |
| `SHA256SUMS` | Checksums of those three outputs |

Check your own build and compare the configuration with the [recorded configuration](results/kernel.config).

```bash
out="$HOME/ubuntu-kernel-build-output"
(cd "$out" && sha256sum -c SHA256SUMS)
diff -u results/kernel.config "$out/kernel.config"
```

### Build options

| Variable | Purpose |
| --- | --- |
| `JOBS` | Parallel build jobs, default 4 |
| `PORT_IO` | Set to 1 to enable and verify `CONFIG_X86_IOPL_IOPERM` for privileged guest port markers. Default 0 keeps the historical minimal configuration. |
| `BUILD_DIR` | Dedicated output directory without whitespace. Pass its `bzImage` path to the smoke test explicitly. |
| `SOURCE_DEB` | Local copy of the pinned Ubuntu source package if the configured APT repositories no longer carry it |
| `LIBELF_DEB` | Optional trusted amd64 `libelf-dev` package to extract locally on a host with the matching `libelf.so.1` runtime |
| `QEMU_BIN` | Path to the QEMU system emulator used by the smoke test, default `qemu-system-x86_64` |

To use a cached source package and a separate output directory, run

```bash
out="$HOME/qemu-kernel-rebuild"
SOURCE_DEB="/path/to/linux-source-6.8.0_6.8.0-155.155_all.deb" BUILD_DIR="$out" bash build.sh
bash smoke-test.sh "$out/bzImage"
```

## Timer experiments

The original minimal kernel uses a serial port for one-shot markers. The sleep probe also needs `CONFIG_X86_IOPL_IOPERM=y`. Build a guest with this option in a separate directory using `PORT_IO=1 BUILD_DIR="$HOME/guest-io" bash build.sh`. The rebuilt image matched the recorded control byte for byte.

To build all four images, follow the [experiment recipe](experiments/README.md) and run `JOBS=6 bash experiments/build-controls.sh`. The normal build never applies the experimental patch. All four report `6.8.12-timerlab`, so use [the image digests](results/clock-controls/SHA256SUMS) to identify them.

| Image | Change from the port-enabled control | Observed result on WSL2 |
| --- | --- | --- |
| `control` | [Minimal configuration with guest port access](results/clock-controls/kernel.config) | The packaged Ubuntu guest and this kernel each passed 60 of 60 sleep groups. |
| `delay` | [Add 60 ms to one-shot expiry](experiments/oneshot-delay.patch) for the named test task, with the control config unchanged | The control missed 0 of 36 deadlines and this image missed 36 of 36. TimerLab flagged a regression in 7 of 12 clock and mode combinations. |
| `full` | [Enable full tickless capability](results/clock-controls/full.config) without a `nohz_full=` CPU list | Both guests met all 36 deadlines. The median paired change was +0.079 ms. TimerLab detected no regression. |
| `pm` | [Enable PM and BLK_PM](results/clock-controls/pm.config) | Both guests met all 36 deadlines. The median paired change was −0.229 ms. One case lacked enough usable rounds, so the comparison was inconclusive. |

The patch changes the requested expiration for a disposable guest test. It does not reproduce late interrupt delivery. The configuration comparisons ran after the host clock rate had settled. They leave open why the original minimal kernel missed more deadlines during a WSL clock slowdown. [TimerLab's 26-boot study](https://github.com/Saiikishen/ubuntu-kernel-timers/tree/main/results/clock-review) contains the paired measurements, clock samples, CPU masks and replay commands.

## What the boot check covers

[The smoke test](smoke-test.sh) compiles [a minimal init process](tests/init.c) and generates a temporary gzip initramfs. It runs QEMU with TCG, two CPUs, 256 MiB RAM, a serial console, no network adapter and no persistent disk. A 60-second timeout bounds the boot. The script requires a guest confirmation on the console and a clean QEMU exit. This exercises boot and userspace startup. It makes no claim about timer latency or production suitability.

## Source and configuration

The pinned source is Ubuntu `linux-source-6.8.0` version `6.8.0-155.155`. The expected package SHA-256 is `b580f0485d883b864f5d0f4e791d0ec6e2ba8bec626b3b406589c92f1309b2d9`. The source Makefile reports Linux 6.8.12. The original `-timerlab` release suffix is retained so the configuration can be compared directly with earlier experiments.

| Area | Selected configuration |
| --- | --- |
| Guest | x86-64 SMP, up to eight CPUs, KVM guest support, paravirtual clock and HPET |
| Boot | gzip initramfs, ELF programs, serial 8250 console and `devtmpfs` |
| Timers | High-resolution timers, POSIX timers, tickless idle and 250 Hz scheduler tick |
| Scheduling and power | `PREEMPT_NONE`, power management disabled |
| Inspection | `/proc/config.gz` and sysfs |

The [checksums](results/SHA256SUMS), [toolchain versions](results/toolchain.txt), [release](results/kernel.release) and [boot transcript](results/boot.log) document the reference build. The image and Ubuntu source stay outside Git. Compiler versions and build metadata can change the binary hash even when the configuration matches.

This recipe originated in [the original build script](https://github.com/Saiikishen/ubuntu-kernel-timers/blob/38db00bf1a0617dc8c402ac8312237e2060d7b9f/scripts/build-kernel.sh). The standalone project only needs Ubuntu's source package and the build tools above. [TimerLab](https://github.com/Saiikishen/ubuntu-kernel-timers) is a separate tool that can take the finished image as input for timing experiments.
