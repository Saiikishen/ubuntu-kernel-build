# TimerLab guest controls

Use Ubuntu amd64 with the normal [build prerequisites](../README.md#build), installed libelf development files and GNU patch. The script creates a fresh directory under your Linux home, checks the pinned Ubuntu source package and builds four guest images. It does not install them. Use QEMU with a disposable initramfs only.

```bash
JOBS=6 bash experiments/build-controls.sh
# If needed, set SOURCE_DEB to a cached copy of the pinned package first.
```

| Image | Difference from control |
| --- | --- |
| control | Minimal kernel with CONFIG_X86_IOPL_IOPERM=y for the port-based sleep probe |
| delay | Identical resolved config, [one experimental patch](oneshot-delay.patch) |
| full | Select NO_HZ_FULL instead of NO_HZ_IDLE, with its Kconfig dependencies |
| pm | Enable PM and its resolved dependencies, starting from control again |

All four report the same kernel release. Identify them by [SHA-256](../results/clock-controls/SHA256SUMS). The recorded study started from the earlier resolved minimal config, enabled X86_IOPL_IOPERM and ran olddefconfig. The script automates the equivalent options from allnoconfig. Compare your resolved configs against [the recorded files](../results/clock-controls/) since compiler and Kconfig changes can affect the result. The delay image uses kernel.config unchanged.

All four experiment images used Ubuntu GCC `13.3.0-6ubuntu2~24.04.2`. The [historical minimal build](../results/kernel.config) used `13.3.0-6ubuntu2~24.04.1`. The control therefore differs from that earlier build in both the port option and compiler package revision.

The patch adds 60 ms to the requested expiration in common_timer_set for POSIX one-shots issued by a task named `oneshot-traced`. The name selects the test process and provides no access control. The shift applies to relative and absolute requests. It does not simulate a late interrupt, delay the CPU, alter timekeeping, or affect periodic requests. It tests whether the end-to-end measurement detects a known increase. Never deploy this patch on a host or production guest.

For the two configuration comparisons the script first restores the original source, then starts each build from the resolved control configuration. The test used no `nohz_full=` CPU list. Full tickless capability by itself does not put CPUs into adaptive-tick mode. The PM build also enables BLK_PM. Compare the actual config files before interpreting either result.

Use the control image as the baseline and each other image in turn as the candidate in a separate [TimerLab](https://github.com/Saiikishen/ubuntu-kernel-timers) lab directory. Keep the probe and QEMU binary fixed. Choose `--nohz-off` for the injected comparison and default idle behaviour for the configuration comparisons. Archive the image hashes alongside the result.

The [recorded experiment and commands](https://github.com/Saiikishen/ubuntu-kernel-timers/tree/main/results/clock-review#reproduce-on-linux) show how to create the separate baseline directory. In the [injection report](https://github.com/Saiikishen/ubuntu-kernel-timers/blob/main/results/clock-review/delay/regression/report.md), the two image digests correspond to `control` and `delay` in [SHA256SUMS](../results/clock-controls/SHA256SUMS).
