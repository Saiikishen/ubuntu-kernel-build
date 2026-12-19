#!/usr/bin/env bash
# Boot a two-CPU, diskless guest. The static /init checks the guest itself.
set -euo pipefail

if (( $# > 1 )); then
    echo "Usage: bash smoke-test.sh [path/to/bzImage]" >&2
    exit 2
fi
image=${1:-"$HOME/ubuntu-kernel-build-output/bzImage"}
qemu=${QEMU_BIN:-qemu-system-x86_64}
here=$(cd "$(dirname "$0")" && pwd)
[[ -s "$image" ]] || { echo "Missing kernel image: $image" >&2; exit 1; }

work=$(mktemp -d /tmp/kernel-smoke.XXXXXXXX)
cleanup() {
    rm -f -- "$work/init" "$work/guest.cpio.gz" "$work/serial.log"
    rmdir -- "$work/dev" "$work"
}
mkdir "$work/dev"
trap cleanup EXIT
gcc -static -Os -s -Wall -Wextra -Werror "$here/tests/init.c" -o "$work/init"
(
    cd "$work"
    printf '%s\n' dev init | cpio --quiet -o -H newc --owner=0:0 | gzip -n > guest.cpio.gz
)

timeout -k 5s 60s "$qemu" -machine pc -accel tcg -cpu max -smp 2 -m 256M \
    -nic none -display none -monitor none -serial stdio -no-reboot \
    -kernel "$image" -initrd "$work/guest.cpio.gz" \
    -append 'console=ttyS0,115200 rdinit=/init panic=-1 loglevel=4' </dev/null \
    | tr -d '\r' | tee "$work/serial.log"
grep -Eq '^BOOT_OK Linux [^ ]+ x86_64 pid=1 cpus=2$' "$work/serial.log" || {
    echo "Guest did not confirm a two-CPU x86_64 boot" >&2
    exit 1
}
