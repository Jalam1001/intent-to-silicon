# Cost and effort log

Javed asked on 2026-12-14 to track what this project actually costs. Times are UTC.

## Money

- Hardware: none bought. v0.1 runs only in QEMU (Termux on Android). The
  Raspberry Pi 3 Model B ($35, Adafruit product 3055, checked 2026-12-14) is the
  reference board, not a purchase.
- Paid services: none so far. The GitHub repository is free.

## Wall-clock time

| Milestone | Start | End | Notes |
|---|---|---|---|
| PRD received | 2026-12-14 19:16 | | |
| 1-4: board, boot code, kernel, calculator (first working build) | 19:16 | about 19:31 | Includes building QEMU 11.1.4 from source to match Termux |
| Board alternatives (Allwinner, RISC-V, Rockchip) | 19:31 | 19:38 | Javed stayed with the Pi 3 |
| Repository created and first push | 19:39 | 19:41 | |
| 5: automated tests (boot, functional, security, crash recovery, mutation, delivery) and run.sh | 19:41 | 19:50 | 148 + 5 + 27 checks |
| Docs, CI workflows, release candidate | 19:47 | 20:02 | release itself waits for Javed |
| v0.1-rc1 published, repo made public, run.sh checked from GitHub | 20:06 | 20:30 | Javed published and changed visibility |
| 7: Android test, first try | 20:30 | 20:41 | QEMU could not start on the phone (missing libssl.so.4); run.sh reported it wrongly |
| run.sh fixes and v0.1-rc2 | 20:37 | 20:48 | |
| 7: Android test passes on rc1 after pkg upgrade | 20:41 | 20:46 | direct QEMU launch; 2+2, 2*3, 3/2 correct, 2x3 rejected |
| v0.1 final-release PRD received | 21:03 | | |
| Security and resource verification | 21:04 | 21:12 | isolation evidence 53/53, resource verification 11/11 |
| Paused: Claude plan's 5-hour limit reached | about 21:12 | 2026-12-15 00:15 | resumed at Javed's request ("Restart at 7:10 PM" New York time) |
| Physical Pi 3 package pushed | 2026-12-15 00:15 | 00:15 | prepared before the pause |
| run.sh self-update; delivery test fix | 00:16 | 00:23 | 42/42 delivery checks |
| Architecture document and assembly-only check | 00:23 | 00:26 | 13/13 |
| Full test run, release notes, cost log | 00:26 | 00:31 | every suite passes; v0.1 ready to publish |

| v0.2 PRD received (RISC-V K230) | 2026-12-15 00:55 | | |
| QEMU k230 machine studied (QEMU 11.1.4 source, Termux packages) | 00:56 | 01:05 | k230 is in Termux's qemu-system-riscv64-headless |
| RISC-V boot stage, kernel, TUI calculator (first working build) | 01:05 | 01:19 | 293 random expressions matched Python |
| Security test app, build script, boot stage moved to its own page | 01:19 | 01:25 | boot 370 ms to about 3.6 ms in QEMU |
| K230 test suite (121 checks, 5 weakened kernels) | 01:25 | 01:31 | |
| run.sh for both targets, release files, CI with QEMU 11.1.4 | 01:31 | 01:37 | 58/58 delivery checks |
| Full local test run, README, website, docs | 01:37 | 01:50 | every suite passes |

| v0.3 PRD received (Orange Pi Zero 2, new QEMU machine) | 2026-12-15 03:58 | | |
| H616 manual, device tree, U-Boot boot format; QEMU machine written and built | 03:58 | about 04:15 | 628-line patch on QEMU 11.1.4 |
| QEMU built for Termux and tested in a Termux container (GitHub Actions) | about 04:05 | about 04:20 | route confirmed to Javed |
| H616 boot stage, kernel and calculator port; first boot | about 04:15 | about 04:28 | |
| H616 tests (113 checks, 6 weakened kernels), image trimmed to 18,432 bytes | 04:28 | 04:37 | |
| run.sh third target, delivery tests (74), CI and release wiring | 04:37 | 04:46 | v0.1 148/148 and v0.2 121/121 still pass |
| README, website, docs | 04:46 | | |

| v0.4 asked for (kernel timer, Javed's "Do it") | 2026-12-29 22:25 | | |
| Timer design; QEMU 11.1.4 rebuilt in this session | 22:26 | about 22:35 | |
| Pi 3 timer, security attempts, tests (159 checks) | about 22:35 | about 22:45 | |
| Orange Pi timer (GIC-400) and tests (122 checks) | about 22:45 | about 22:55 | |
| K230 timer (Sstc) and tests (129 checks) | about 22:55 | about 23:00 | |
| Full test run, release notes, README, website numbers | about 23:00 | | |

Active working time for v0.1, including rc1 and rc2: about 2 h 15 min (19:16-21:12 and
00:15-00:31 UTC), plus the 3-hour pause for the usage limit.

Active working time for v0.2 up to the release being ready: about 55 minutes
(00:55-01:50 UTC).

## Claude plan usage

Readings come from Javed's Claude plan. Plan usage isn't split by project, so
any other use in the same window is counted too: treat these as upper bounds.

| Time | Weekly limit used | 5-hour window used |
|---|---|---|
| 2026-12-14 19:39 (baseline) | 14% | 33% |
| 2026-12-14 20:03 (release candidate ready) | 18% | 60% |
| 2026-12-14 21:04 (final-release PRD received) | 23% | 89% |
| 2026-12-14 about 21:12 | - | 100% (limit reached; work paused) |
| 2026-12-15 00:15 (5-hour window reset; work resumed) | - | reset |
| 2026-12-15 00:36 (v0.1 ready to publish) | 31% | 37% |
| 2026-12-15 01:59 (v0.2 ready to publish) | 41% | 94% |
| 2026-12-15 03:58 (v0.3 PRD received) | 41% | - |
| 2026-12-15 04:46 (v0.3 tests passing) | 41% | 39% |
| 2026-12-15 13:30 (v0.3 released and verified) | 41% | 0% |
| 2026-12-29 23:10 (v0.4 testing; the weekly limit had reset) | 7% | 5% |

From the final-release PRD to v0.1 ready, the weekly reading rose from 23% to 31%; the
whole project so far, from the 14% baseline, used about 17 points of a week's limit
(upper bound, as above). Money spent: $0.

v0.2, from its PRD to the release being ready to publish, used about 10 points of the
week (31% to 41%, upper bound). The 5-hour window was at 94% when v0.2 was ready.
Money spent on v0.2: $0.

v0.3: at the start the main chat noted that this week's Claude Duet credit stood at $14
used. Money spent on hardware for v0.3: $0. The Termux build of QEMU runs on GitHub's
runners (about 30 minutes per build, one ARM64 runner for the container test), free on
a public repository.

## CI minutes (GitHub Actions)

The repository's CI (build and all tests on every push) and release workflow run on
GitHub Actions, on GitHub's Linux runners. GitHub's free plan includes 2,000 minutes a
month for private repositories; public repositories are not charged. No money spent.

| Run | Start | Minutes | Result |
|---|---|---:|---|
| CI on f694934 | 2026-12-14 19:51 | 6 | failed: delivery test hung (test bug, fixed) |
| CI on 634a04d | 2026-12-14 19:59 | 3 | passed |

All workflow runs up to 2026-12-15 00:28 (14 runs: 13 CI, 1 release), from GitHub's
timing API: 39.4 minutes in total, of which one CI run on fcc4fdd took 15 minutes
(most of it waiting for a runner). One run failed (f694934, a test bug, fixed); all
others passed. Cost: $0, the repository is public.

From v0.2 the CI and release workflows also build QEMU 11.1.4 from source, because
Ubuntu's QEMU has no k230 machine. The first build took about 5 minutes; later runs
reuse it from the Actions cache. Still $0 on a public repository.

## v0.5: language model on the Pi 3 (2026-12-30)

- Plan usage read at 02:40 UTC Dec 30, during the build: week 18% used (resets Jan 4 12:00 UTC), 5-hour window 75% used. Plan
  usage is not split by project, so these are upper bounds for this work.
- Money spent: $0. No hardware. The stories15M weights (60.8 MB, MIT licence) are a free
  download from huggingface.co; GitHub's runners download them in CI and in the release
  workflow, $0 on a public repository.
- CI: the build-and-test workflow now also downloads the model (cached after the first
  run) and runs the language model suites on two QEMU versions plus the weakened model
  kernels, about 15 minutes more per run.

## v0.6: the assembly engine (2026-12-30)

- Plan usage read at 15:35 UTC Dec 30, near the end of the build: week 34% used (resets
  Jan 4 12:00 UTC), 5-hour window 75% used. Plan usage is not split by project, so these
  are upper bounds for this work.
- Money spent: $0. No hardware, no new downloads beyond the free model and QEMU sources.
- CI: the build-and-test workflow now also runs the assembly engine suites on two QEMU
  versions and the engine comparison with the real weights, about 15 minutes more per
  run (run 52772990896: 39 minutes in all).
