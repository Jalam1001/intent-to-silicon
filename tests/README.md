# Tests

All tests run the real images in QEMU. Needs `qemu-system-aarch64` with the `raspi3b`
machine, Python 3 (standard library only), `curl` and the build tools from `build.sh`.

```
./build.sh
python3 -I tests/run_tests.py          # boot, functional, security, crash recovery, timing
tests/mutation_test.sh                  # weakened kernels must fail the security tests
tests/delivery_test.sh                  # run.sh: install, update, corrupt, interrupted, offline, rollback
```

Options: `run_tests.py --qemu PATH --qemu-arg ARG` for another QEMU build,
`--suites boot,functional,security,perf` for a subset. Reports and raw serial logs go to
`tests/results/latest/`. The committed results for each release are in
`tests/results/<tag>/`.

- `qemu_session.py` drives the serial console. It waits for the prompt before typing,
  because input sent before the kernel sets up the UART is dropped.
- `release_server.py` stands in for github.com in the delivery tests, so that corrupt
  files and dropped connections can be produced on purpose.
