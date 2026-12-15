# Test results, v0.1

Run by `tests/run_all.sh` on 2026-12-15 00:28 UTC, 69 s,
source commit 3d872e2,
host Linux x86_64, Intel(R) Xeon(R) Processor @ 2.30GHz.

| Suite | Result | Logs |
|---|---|---|
| build | PASS | build.log |
| all target code is ARM64 assembly | PASS (13 of 13 assembly checks passed) | verify_assembly.log |
| boot, functional, security, timing: QEMU 11.1.4 | PASS (148 of 148 checks passed. Report: tests/results/v0.1/qemu-11.1.4/report.md) | qemu-11.1.4/report.md |
| boot, functional, security, timing: QEMU 8.2.2 | PASS (148 of 148 checks passed. Report: tests/results/v0.1/qemu-8.2.2/report.md) | qemu-8.2.2/report.md |
| security tests catch weakened kernels | PASS (5 of 5 weakened kernels were caught) | mutation.txt |
| delivery (run.sh) | PASS (42 of 42 delivery checks passed) | delivery.txt, delivery.log |
| isolation evidence (QEMU 11.1.4) | PASS (53 of 53 isolation evidence checks passed) | isolation/, docs/security-report.md |
| resource verification (QEMU 11.1.4) | PASS (11 of 11 resource checks passed) | resources/, docs/resource-report.md |
| release files, checksums, reproducible SD card zip | PASS | release.txt |

system.img SHA-256: `3b7c3700cb17a9b7cc531a401e34e67a29811a307de27e4294d7be9a8d2780db`, 13824 bytes.
