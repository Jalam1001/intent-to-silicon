# Test results, v0.4

Run by `tests/run_all.sh` on 2026-12-29 23:08 UTC, 879 s,
source commit 3824049,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.10GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| all target code is ARM64 assembly | PASS (13 of 13 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (159 of 159 checks passed. Report: tests/results/v0.4/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| boot, functional, security, timing: QEMU 8.2.2 | PASS (159 of 159 checks passed. Report: tests/results/v0.4/qemu-8.2.2/report.md) | qemu-8.2.2/report.md |
| security tests catch weakened kernels | PASS (7 of 7 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (74 of 74 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (56 of 56 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (11 of 11 resource checks passed) | resources/, docs/resource-report.md |
| RISC-V K230 suites (QEMU 11.1.4) | PASS (129 of 129 checks passed) | k230/report.md |
| RISC-V K230: weakened kernels caught | PASS (7 of 7 weakened kernels were caught) | k230-mutation.txt |
| all RISC-V target code is assembly | PASS (11 of 11 K230 assembly checks passed) | k230-verify_assembly.log |
| Orange Pi Zero 2 H616 suites (QEMU 11.1.4, orangepi-zero2) | PASS (122 of 122 checks passed) | h616/report.md |
| H616: weakened kernels caught | PASS (8 of 8 weakened kernels were caught) | h616-mutation.txt |
| all H616 target code is assembly | PASS (11 of 11 H616 assembly checks passed) | h616-verify_assembly.log |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `84a54348440ce21ad5fb77ce810f6bf747a93d4d3e69d7466688d73883746363`, 14048 bytes.

system-riscv64.img SHA-256: `f29a520903255c6b8b7175aa11b843b798a947aaafab4465b75edf5910a659cf`, 16352 bytes.

sdcard-h616.img SHA-256: `f699d8a7314a8113863eb266af6a3b03dd0f896283ff1417b2f6b7bcec8836fc`, 65536 bytes (BOOT0 18432 bytes).
