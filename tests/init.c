/* Minimal PID 1 for the disposable QEMU boot check. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/utsname.h>
#include <termios.h>
#include <unistd.h>

int main(void)
{
    struct utsname kernel;
    cpu_set_t cpus;

    if (getpid() != 1 || mount("devtmpfs", "/dev", "devtmpfs", 0, NULL))
        return 1;
    int console = open("/dev/console", O_WRONLY);
    if (console < 0)
        return 1;

    if (uname(&kernel) || strcmp(kernel.machine, "x86_64") ||
        sched_getaffinity(0, sizeof(cpus), &cpus) || CPU_COUNT(&cpus) != 2)
        dprintf(console, "BOOT_FAILED unexpected architecture or CPU count\n");
    else
        dprintf(console, "BOOT_OK %s %s %s pid=%d cpus=%d\n",
                kernel.sysname, kernel.release, kernel.machine, getpid(), CPU_COUNT(&cpus));

    tcdrain(console);
    reboot(RB_AUTOBOOT); /* -no-reboot makes QEMU exit. */
    return 1;
}
