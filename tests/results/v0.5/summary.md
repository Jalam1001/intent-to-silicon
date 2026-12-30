# Test results, v0.5

Run by `tests/run_all.sh` on 2026-12-30 02:36 UTC, 1432 s,
source commit 032af37 with uncommitted changes,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.10GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| calculator images: all target code is ARM64 assembly (the v0.5 model app is C) | PASS (13 of 13 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (159 of 159 checks passed. Report: tests/results/v0.5/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| boot, functional, security, timing: QEMU 8.2.2 | PASS (159 of 159 checks passed. Report: tests/results/v0.5/qemu-8.2.2/report.md) | qemu-8.2.2/report.md |
| security tests catch weakened kernels | PASS (7 of 7 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (89 of 89 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (56 of 56 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (11 of 11 resource checks passed) | resources/, docs/resource-report.md |
| RISC-V K230 suites (QEMU 11.1.4) | PASS (129 of 129 checks passed) | k230/report.md |
| RISC-V K230: weakened kernels caught | PASS (7 of 7 weakened kernels were caught) | k230-mutation.txt |
| all RISC-V target code is assembly | PASS (11 of 11 K230 assembly checks passed) | k230-verify_assembly.log |
| Orange Pi Zero 2 H616 suites (QEMU 11.1.4, orangepi-zero2) | PASS (122 of 122 checks passed) | h616/report.md |
| H616: weakened kernels caught | PASS (8 of 8 weakened kernels were caught) | h616-mutation.txt |
| all H616 target code is assembly | PASS (11 of 11 H616 assembly checks passed) | h616-verify_assembly.log |
| language model suites (QEMU 11.1.4) | PASS (62 of 62 checks passed) | llm/report.md |
| language model boot, functional, security (QEMU 8.2.2) | PASS (54 of 54 checks passed) | llm-qemu-8.2.2/report.md |
| model kernel: weakened kernels caught | PASS (6 of 6 weakened model kernels caught) | llm-mutation.txt |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `4c296ce1727569501e9b5b4220d128e82f2942ad3735944dd360fff223e4195d`, 14048 bytes.

system-riscv64.img SHA-256: `0abb7af8ca4ed99671ca108e1581f0e2db645a80a853028879994d5570efda0f`, 16352 bytes.

sdcard-h616.img SHA-256: `33eb9ef9df41be66305095fce0e906c3e93923895b5476dd39db7d67da6ed850`, 65536 bytes (BOOT0 18432 bytes).

llm-pi3.img SHA-256: `a20cb90d2d1b01aa5571aadfa5d76218a359787272a502b7d5646b4ec92e1cef`, 26520 bytes.
