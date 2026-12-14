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

## Claude plan usage

Readings come from Javed's Claude plan. Plan usage isn't split by project, so
any other use in the same window is counted too: treat these as upper bounds.

| Time | Weekly limit used | 5-hour window used |
|---|---|---|
| 2026-12-14 19:39 (baseline) | 14% | 33% |
| 2026-12-14 20:03 (release candidate ready) | 18% | 60% |

## CI minutes (GitHub Actions)

The repository's CI (build and all tests on every push) and release workflow run on
GitHub Actions, on GitHub's Linux runners. GitHub's free plan includes 2,000 minutes a
month for private repositories; public repositories are not charged. No money spent.

| Run | Start | Minutes | Result |
|---|---|---:|---|
| CI on f694934 | 2026-12-14 19:51 | 6 | failed: delivery test hung (test bug, fixed) |
| CI on 634a04d | 2026-12-14 19:59 | 3 | passed |
