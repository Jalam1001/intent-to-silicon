# Test results, v0.2

Run by `tests/run_all.sh` on 2026-12-15 01:39 UTC, 232 s,
source commit 19dd8b9 with uncommitted changes,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.30GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| all target code is ARM64 assembly | PASS (13 of 13 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (148 of 148 checks passed. Report: tests/results/v0.2/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| security tests catch weakened kernels | PASS (5 of 5 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (58 of 58 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (53 of 53 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (11 of 11 resource checks passed) | resources/, docs/resource-report.md |
| RISC-V K230 suites (QEMU 11.1.4) | PASS (121 of 121 checks passed) | k230/report.md |
| RISC-V K230: weakened kernels caught | PASS (5 of 5 weakened kernels were caught) | k230-mutation.txt |
| all RISC-V target code is assembly | PASS (11 of 11 K230 assembly checks passed) | k230-verify_assembly.log |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `19c8f17fc061759bfff5379b0a21cecc1f67b306b9fd73393687ef67956d2abf`, 13824 bytes.

system-riscv64.img SHA-256: `21e23a8f536f7d0f0c1cdcc316658d1238660e189670db4c4ce53c24730d0cd4`, 15904 bytes.
