# Delivery: run.sh on Android (Termux)

## One-time setup

```
pkg install qemu-system-aarch64-headless qemu-system-riscv64-headless curl
curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
```

After that, every time:

```
bash run.sh
```

Install only the QEMU you need: `qemu-system-aarch64-headless` runs the ARM64 (Pi 3)
target, `qemu-system-riscv64-headless` the RISC-V (K230) target.

## Three targets (from v0.3)

A v0.3 release adds `sdcard-h616.img` (Orange Pi Zero 2, Allwinner H616) and
`qemu-system-aarch64-i2s`, this project's QEMU with the `orangepi-zero2` machine, built
for Android Termux. Both are listed in `SHA256SUMS`.

- The menu has a third choice (3, the default the first time); `--target h616` (or
  `orangepi`, `zero2`) chooses it directly.
- On Termux on 64-bit ARM, run.sh downloads `qemu-system-aarch64-i2s` (about 31 MB) with
  the release, checks it, makes it executable and uses it for the Orange Pi. It needs
  the libraries of Termux's `qemu-system-aarch64-headless` package; if that is missing,
  run.sh says so with the `pkg install` command. Elsewhere the file is not downloaded,
  and `I2S_QEMU_H616` names a QEMU built with the patch (`I2S_FETCH_QEMU=1` downloads it
  anyway).
- QEMU needs a writable SD card image, so run.sh starts a copy in
  `~/.intent-to-silicon/run/`; the release directory is never changed.
- A release installed by an older launcher, without the new files, is completed on the
  next run. The v0.2 launcher on the phone updates itself to the v0.3 launcher first.
- The delivery tests cover all of this: 74 checks, among them a corrupt SD card image,
  a changed QEMU file, a QEMU without the machine, and the v0.2 launcher's update.

## Two targets (from v0.2)

A v0.2 release carries two images: `system.img` (ARM64, Raspberry Pi 3) and
`system-riscv64.img` (RISC-V, Kendryte K230). Both are listed in `SHA256SUMS` and
`manifest.txt` and checked the same way.

- In a terminal, `bash run.sh` asks which one to start (1 ARM64, 2 RISC-V) and remembers
  the answer in `~/.intent-to-silicon/target`; Enter takes the remembered one (RISC-V the
  first time).
- `bash run.sh --target riscv64` (or `k230`, `riscv`) and `--target arm64` (or `pi3`,
  `arm`) choose without asking and are remembered too.
- Without a terminal (scripts) it uses the remembered target, or ARM64.
- RISC-V starts `qemu-system-riscv64 -M k230 -bios system-riscv64.img -nographic
  -no-reboot`; ARM64 starts the same command as in v0.1.
- Each target checks only its own QEMU: a missing `qemu-system-riscv64` or one without
  the `k230` machine is reported with the `pkg install` command to fix it.
- Rolling back to v0.1, which has no RISC-V image, works; asking it for RISC-V says that
  RISC-V arrived in v0.2.
- If an installed release is incomplete or a file no longer matches its checksum, the
  next run installs it again.
- The v0.1 launcher updates itself to the v0.2 launcher on its first run, then installs
  v0.2 (tested in `tests/delivery_test.sh` with the real v0.1 `run.sh`).

## What run.sh does

1. Detects Android and Termux (`$TERMUX_VERSION` / `$PREFIX`), prints the Android version.
2. Checks that `qemu-system-aarch64` exists and has the `raspi3b` machine.
3. Asks GitHub for the latest stable release by following
   `https://github.com/Jalam1001/intent-to-silicon/releases/latest` (no API token, no rate limit).
4. Compares it with the installed version (`v0.10` > `v0.9`; `v0.1` > `v0.1-rc1`).
5. Downloads `system.img`, `manifest.txt` and `SHA256SUMS` only if the release is newer.
6. Checks both files against `SHA256SUMS` and the manifest's tag against the release.
7. Moves the verified release into place with a rename, keeping the one it replaces.
8. Re-checks the installed files and launches
   `qemu-system-aarch64 -M raspi3b -kernel system.img -nographic -no-reboot`.
9. Prints the installed version before launch; the system prints it again at boot.
10. Works offline: if GitHub can't be reached it launches the installed release.
11. Rolls back with `bash run.sh --rollback`; `--use <tag>` picks any installed release,
    `--list` shows them, `--offline` skips the network.
12. Updates itself (from v0.1 on): see below.

Files are kept in `~/.intent-to-silicon/releases/<tag>/`, with `current` and `previous`
symlinks. Every release you install stays there, so you can go back to any of them.

## Atomic updates

A download goes into `~/.intent-to-silicon/staging/` first. Only when every file has
arrived and matched its checksum is the directory renamed into `releases/`, and only then
is the `current` symlink replaced (also by rename). If the download is interrupted, the
phone loses power or a file is corrupt, the staging directory is discarded and the old
release keeps working.

## Launcher self-update

From v0.1, each release carries its own `run.sh`, listed in `SHA256SUMS` beside the
image and the manifest. After an online check finds the newest release and it is
installed and verified, run.sh compares that release's `run.sh` with itself. If they
differ, it:

1. checks the new file against `SHA256SUMS` again and checks that bash can parse it;
2. writes it beside the running script as `run.sh.new.<pid>`, with the same permissions;
3. saves the old script as `~/.intent-to-silicon/run.sh.previous`;
4. renames the new file over the old one (atomic; the running bash keeps reading the
   old file, so a script never changes under itself while it runs);
5. starts the new script once with the same arguments (`I2S_SELF_UPDATED=1` stops a loop).

It never happens with `--offline`, `--rollback`, `--use` or `--list`, so going back to an
older release never brings back an older launcher. To keep your own copy unchanged, pass
`--no-self-update` or set `I2S_NO_SELF_UPDATE=1`. If the directory holding run.sh is not
writable, run.sh says so and carries on with itself. To undo a launcher update:
`cp ~/.intent-to-silicon/run.sh.previous run.sh`.

Backward compatibility: the v0.1-rc1 launcher that is already on the phone ignores the
extra `run.sh` line in `SHA256SUMS`, so it installs and runs v0.1 unchanged (tested).
It cannot update itself, because it predates this feature, so moving to the self-updating
launcher takes one last manual download:

```
curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
```

After that, launcher changes arrive with releases.

The trust is the same as for the image: the new `run.sh` is accepted only if it matches
the checksum published in the same release, fetched over HTTPS from github.com. A
publisher signature would strengthen both (see below).

## Integrity is not authentication

The SHA-256 check proves the files you have are the files listed in that release's
`SHA256SUMS`, so a truncated or corrupted download is caught. It does not prove who
published them: `SHA256SUMS` comes from the same release, so anyone able to publish a
release on the repository (or to take over the account) could publish matching bad files.

What does authenticate the publisher today is weaker and indirect: the download uses
HTTPS to github.com, so you get what the repository's owner published. A real publisher
signature (for example an SSH or minisign signature checked against a public key that
run.sh already carries) would close that gap; it is not in v0.1.

## Tests

`tests/delivery_test.sh` builds two real releases (v0.1 and v0.2, each image prints its
own version), serves them from `tests/release_server.py` in the same URL layout as
github.com, and runs the real `run.sh` through first install, no update, newer release,
corrupt image, interrupted download, offline, `--offline`, rollback, `--use`, `--list`,
a tampered installed image, a QEMU that cannot start, a slow QEMU machine list, the
launcher self-update (applied once, opt-out by flag and by variable, backup kept, no
downgrade on rollback, a tampered `run.sh` in a release refused, an older release with
no `run.sh` still installed), the v0.1-rc1 launcher installing a release that lists
`run.sh`, and a first install while offline. From v0.2 it also covers the RISC-V
target: a corrupt RISC-V image refused, first install booting the K230, the remembered
target, `--target` and its aliases, an unknown target, a missing QEMU or one without
the `k230` machine, a release without a RISC-V image, a tampered installed RISC-V image
repaired, the menu on a real terminal, and the real v0.1 launcher updating itself and
then installing v0.2 (58 checks in all). Each launch boots the
image in QEMU and runs a calculation. A local server is used because a corrupt file or a
dropped connection cannot be forced on github.com; run.sh is also run against the real
GitHub release before it is handed over.
