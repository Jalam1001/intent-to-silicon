# Verification report, v0.4 (kernel timer)

Every result below was produced by running the images in QEMU, which is emulation, not
hardware. Nothing was run on a physical Raspberry Pi 3, Kendryte K230 or Orange Pi Zero 2.
Javed ran the published release in QEMU in Termux on his phone (row 19).

## Environment

- Source: branch `v0.4-dev`, commit 3824049 (code); results recorded by
  `tests/run_all.sh` on 2026-12-29 23:08 UTC, 879 s (`summary.md`).
- Host: Linux x86_64 (Ubuntu 24.04 container), Intel Xeon @ 2.10 GHz.
- QEMU 11.1.4 built with `scripts/ci_qemu.sh` (this project's orangepi-zero2 patch; the
  Termux version), QEMU 8.2.2 from Ubuntu for the Pi 3 cross-check, QEMU's hotblocks
  plugin for instruction counts.
- GNU binutils 2.42 for AArch64 and RISC-V.
- The same suites also ran in GitHub Actions on the branch: build-and-test run
  52633900467, success. The Termux QEMU (the v0.3 file, checked against v0.3's
  checksums) ran the v0.4 images in a Termux container on an ARM64 runner: termux-qemu
  run 52637950200, success.

## Expected and actual

| # | Requirement | Expected | Actual | Result |
|---|---|---|---|---|
| 1 | Pi 3 kernel stops a runaway app | endless loop stopped about 5 s after it starts | stopped after 5.1 s; 500 timer IRQs from EL0 in QEMU's exception log | PASS |
| 2 | K230 kernel stops a runaway app | same | stopped after 5.1 s | PASS |
| 3 | Orange Pi kernel stops a runaway app | same | stopped after 5.0 s | PASS |
| 4 | Kernel survives the stop | integrity check passes, app restarted | hash unchanged after every attempt on all three | PASS |
| 5 | Waiting is not running | calculator idle 7 s at the prompt still computes | 25*16 = 400 (Pi 3), 1/8 = 0.125 (K230, Orange Pi) | PASS |
| 6 | App cannot switch the timer off | write CNTV_CTL_EL0 (ARM64) / sie, stimecmp (RISC-V) trapped | trapped system register access / illegal instruction | PASS |
| 7 | App cannot reach the interrupt controller | local intc (Pi 3) / GIC (Orange Pi) write faults | data abort on both | PASS |
| 8 | Tests notice a broken timer | weakened kernels caught | Pi 3 7/7, K230 7/7, Orange Pi 8/8 (two timer mutants each) | PASS |
| 9 | Version integrity: v0.3 checks kept | every v0.3 check still runs and passes | Pi 3 148 of the 159, K230 121 of the 129, Orange Pi 113 of the 122 are the v0.3 checks | PASS |
| 10 | Pi 3 suites | all pass on QEMU 11.1.4 and 8.2.2 | 159/159 and 159/159 | PASS |
| 11 | K230 suites | all pass | 129/129 | PASS |
| 12 | Orange Pi suites | all pass | 122/122 | PASS |
| 13 | Launcher (run.sh) | install, update, self-update, offline, rollback, three targets | 74/74 | PASS |
| 14 | Isolation evidence (QEMU exception log) | every EL0 exception is an SVC, a fault or a timer IRQ, all at the vectors | 56/56 | PASS |
| 15 | Resources | sizes add up, RAM in mapped pages | 11/11 | PASS |
| 16 | All target code is assembly | no compiler output, no libraries | Pi 3 13/13, K230 11/11, Orange Pi 11/11 | PASS |
| 17 | Release files reproducible | checksums, SD card zip built twice identical | PASS | PASS |
| 18 | Termux on ARM64 (GitHub Actions, termux-docker container, the release's Termux QEMU) | run.sh boots the v0.4 Orange Pi image and computes; security app passes | 10 PASS: v0.4 banner, 2+2 = 4, sqrt(2), pi*2, clean halt; sectest 28 operations blocked including the endless loop (run 52637950200) | PASS (emulation, container, not a phone) |
| 19 | Phone (Termux on Javed's Android) | v0.4 boots and computes | Javed ran the released run.sh in Termux on his phone, 2026-12-30 00:50 UTC: "All three cases work" (Pi 3, K230, Orange Pi; QEMU on the phone) | PASS (his acceptance, emulation) |
| 20 | Physical boards | timer works on real hardware | no board | NOT TESTED |

## Sizes

| Image | v0.3 | v0.4 |
|---|---:|---:|
| `system.img` (Pi 3) | 13,824 | 14,048 |
| `system-riscv64.img` (K230) | 15,904 | 16,352 |
| `boot0-h616.bin` (Orange Pi) | 18,432 | 18,432 |
| `sdcard-h616.img` (Orange Pi SD card) | 65,536 | 65,536 |

Running memory unchanged: 126,976 B (Pi 3), 90,112 B (K230), 92,160 B SRAM (Orange Pi).
Breakdown per part: `docs/releases/v0.4.md`, `sizes.md`, `sizes-h616.md`.

## Logs

`summary.md` (every suite), `qemu-11.1.4/` and `qemu-8.2.2/` (Pi 3, including
`security.log` with the timer stop and `timer-idle.log`), `k230/`, `h616/`,
`isolation/` (QEMU exception logs), `mutation.txt`, `k230-mutation.txt`,
`h616-mutation.txt`, `delivery.log`, `resources/`.

## Open defects and limits

- None found in the tests.
- The run limit is real time as QEMU sees it; on a heavily loaded host an application
  gets less work done before the limit than on an idle one.
- The limit is a fixed constant (5 s).

## The published release (checked 2026-12-30 about 00:45 UTC)

Javed published v0.4 at 2026-12-29 23:57 UTC. The release workflow (run 52641277130)
passed every test again, ran the Termux container test, attached the files and filled
the title and notes from `docs/releases/v0.4.md`.

| Check | Result |
|---|---|
| 11 files attached (images, Termux QEMU, manifest, SHA256SUMS, run.sh, Pi 3 SD zip, three test reports) | PASS |
| `sha256sum -c SHA256SUMS` on the public downloads | PASS, all 7 entries |
| `system.img`, `system-riscv64.img`, `sdcard-h616.img` are the images tested above (same SHA-256 as `summary.md`) | PASS |
| `qemu-system-aarch64-i2s` is the v0.3 file (aac9cd54..., same as v0.3's SHA256SUMS) | PASS |
| `releases/latest` is v0.4; manifest says version 0.4, source commit ba00644 | PASS |
| `run.sh` from the release: first install of v0.4 verified, then Pi 3 (2 + 2 = 4, 25 * 16 = 400), K230 (2+2 = 4, sqrt(2)), Orange Pi (2+2 = 4, pi*2), each exits and halts | PASS (x86 host, QEMU 8.2.2 and 11.1.4) |
| Website shows v0.4, 410 checks and the new sizes | PASS |
