# Test results, v0.6

Run by `tests/run_all.sh` on 2026-12-30 14:45 UTC, 2090 s,
source commit 97c0d98 with uncommitted changes,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.10GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| ARM64 images: all target code is assembly (calculators and the v0.6 assembly model app; the C model app is left out) | PASS (20 of 20 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (159 of 159 checks passed. Report: tests/results/v0.6/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| boot, functional, security, timing: QEMU 8.2.2 | PASS (159 of 159 checks passed. Report: tests/results/v0.6/qemu-8.2.2/report.md) | qemu-8.2.2/report.md |
| security tests catch weakened kernels | PASS (7 of 7 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (99 of 99 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (56 of 56 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (11 of 11 resource checks passed) | resources/, docs/resource-report.md |
| RISC-V K230 suites (QEMU 11.1.4) | PASS (129 of 129 checks passed) | k230/report.md |
| RISC-V K230: weakened kernels caught | PASS (7 of 7 weakened kernels were caught) | k230-mutation.txt |
| all RISC-V target code is assembly | PASS (11 of 11 K230 assembly checks passed) | k230-verify_assembly.log |
| Orange Pi Zero 2 H616 suites (QEMU 11.1.4, orangepi-zero2) | PASS (122 of 122 checks passed) | h616/report.md |
| H616: weakened kernels caught | PASS (8 of 8 weakened kernels were caught) | h616-mutation.txt |
| all H616 target code is assembly | PASS (11 of 11 H616 assembly checks passed) | h616-verify_assembly.log |
| language model suites, C engine (QEMU 11.1.4) | PASS (68 of 68 checks passed) | llm/report.md |
| language model suites, assembly engine (QEMU 11.1.4) | PASS (42 of 42 checks passed) | llm-asm/report.md |
| assembly engine against the C engine (QEMU 11.1.4) | PASS (34 of 34 checks passed) | llm-compare/report.md |
| language model boot, functional, security (QEMU 8.2.2) | PASS (54 of 54 checks passed) | llm-qemu-8.2.2/report.md |
| assembly engine boot, functional, security (QEMU 8.2.2) | PASS (40 of 40 checks passed) | llm-asm-qemu-8.2.2/report.md |
| model kernel: weakened kernels caught | PASS (6 of 6 weakened model kernels caught) | llm-mutation.txt |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `3481b38ed9c670f39e0ff82a5b1b9401bd590e28984126c6410f65d119caf407`, 14048 bytes.

system-riscv64.img SHA-256: `b8a6ac1e78839a2af15a774701f6f269a815fe3de86ef829759925af840f7c44`, 16352 bytes.

sdcard-h616.img SHA-256: `c24c122f34bef9e95018d7a6cd040335dc5fe2e2c6bb313fffcd611c8c0cc0ab`, 65536 bytes (BOOT0 18432 bytes).

llm-pi3.img SHA-256: `b66991cc680546998825234847d38cc9518cc7e2941e89850138de7215c20eb6`, 26520 bytes.

llm-asm-pi3.img SHA-256: `d536af9c26b497d15cfb6c56beddcb3326898005135f06ca739f85994e7240b4`, 26512 bytes.
