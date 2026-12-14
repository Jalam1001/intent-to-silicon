# Android test of v0.1-rc1 (Milestone 7, first pass)

Run by Javed on his Android phone in Termux, 2026-12-14. Text below is copied from
what he sent; nothing here was simulated.

## Setup

- `pkg install qemu-system-aarch64-headless` (Termux package 1:11.1.4 at install time).
- `curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh`
- `bash run.sh`: downloaded v0.1-rc1 and verified it ("Installed v0.1-rc1 (SHA-256
  verified)."), then stopped with "qemu-system-aarch64 has no raspi3b machine".

## What went wrong, and the fix

Running QEMU directly showed the real error:

    CANNOT LINK EXECUTABLE "qemu-system-aarch64": library "libssl.so.4" not found:
    needed by /data/data/com.termux/files/usr/lib/libspice-server.so

Termux packages were out of step. `pkg upgrade` fixed it. run.sh in rc1 misreported
this as a missing machine; v0.1-rc2's run.sh checks that QEMU starts first and shows
QEMU's own error with the `pkg upgrade` hint.

## Result after pkg upgrade

Command (the image run.sh had installed and verified):

    qemu-system-aarch64 -M raspi3b -kernel ~/.intent-to-silicon/current/system.img -nographic -no-reboot

Output, as sent:

    'calculator' at EL0 (unprivileged), entry 0x200040
    Assembly Calculator
    Enter <integer> <+ - * /> <integer>, for example 25 * 16.
    Type help for details, exit to quit.
    > 2+2
    4
    > 2x3
    Error: invalid input (expected <integer> <+ - * /> <integer>)
    > 2*3
    6
    > 3/2
    1

Passed: the image boots in QEMU's raspi3b machine on Android, the calculator runs at
EL0, results are correct (3/2 = 1 is integer division, rounded toward zero, as
designed) and invalid input is rejected.

Not yet seen on the phone: launching through `bash run.sh` after the upgrade, the
`exit` command and QEMU halting, and the boot banner lines before the calculator.
