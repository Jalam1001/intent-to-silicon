# Test results, v0.3

Run by `tests/run_all.sh` on 2026-12-15 04:51 UTC, 329 s,
source commit b5265e6 with uncommitted changes,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.30GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| all target code is ARM64 assembly | PASS (13 of 13 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (148 of 148 checks passed. Report: tests/results/v0.3/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| security tests catch weakened kernels | PASS (5 of 5 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (74 of 74 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (53 of 53 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (10 of 10 resource checks passed) | resources/, docs/resource-report.md |
| RISC-V K230 suites (QEMU 11.1.4) | PASS (121 of 121 checks passed) | k230/report.md |
| RISC-V K230: weakened kernels caught | PASS (5 of 5 weakened kernels were caught) | k230-mutation.txt |
| all RISC-V target code is assembly | PASS (11 of 11 K230 assembly checks passed) | k230-verify_assembly.log |
| Orange Pi Zero 2 H616 suites (QEMU 11.1.4, orangepi-zero2) | PASS (113 of 113 checks passed) | h616/report.md |
| H616: weakened kernels caught | PASS (6 of 6 weakened kernels were caught) | h616-mutation.txt |
| all H616 target code is assembly | PASS (11 of 11 H616 assembly checks passed) | h616-verify_assembly.log |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `bb8a34a5e9f9ddb2b1f8263be0df432973389529f004896da698a3a63f4a2d77`, 13824 bytes.

system-riscv64.img SHA-256: `c6d6be84bbf007f8e7e3665afd9edf659eb5937b76826eae1f870b37b95e4a7b`, 15904 bytes.

sdcard-h616.img SHA-256: `5ea2830fec25d0b7f4a166e6d07b1df9c45724b07ffa44532b4b4f302401efc7`, 65536 bytes (BOOT0 18432 bytes).
