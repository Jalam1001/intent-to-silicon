# Delivery: run.sh on Android (Termux)

## One-time setup

```
pkg install qemu-system-aarch64-headless curl
curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
```

After that, every time:

```
bash run.sh
```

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

Files are kept in `~/.intent-to-silicon/releases/<tag>/`, with `current` and `previous`
symlinks. Every release you install stays there, so you can go back to any of them.

## Atomic updates

A download goes into `~/.intent-to-silicon/staging/` first. Only when every file has
arrived and matched its checksum is the directory renamed into `releases/`, and only then
is the `current` symlink replaced (also by rename). If the download is interrupted, the
phone loses power or a file is corrupt, the staging directory is discarded and the old
release keeps working.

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
a tampered installed image, and a first install while offline. Each launch boots the
image in QEMU and runs a calculation. A local server is used because a corrupt file or a
dropped connection cannot be forced on github.com; run.sh is also run against the real
GitHub release before it is handed over.
