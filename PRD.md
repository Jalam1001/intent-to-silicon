# Product Requirements Document (PRD)

This is the requirements document as Javed wrote it on 2026-12-14. Decisions made since
(board choice and so on) are recorded in `docs/`, not edited into this file.

```
Product Requirements Document (PRD)

Intent to Silicon — v0.1

GitHub repository: "intent-to-silicon"

Development agent: Anthropic Duet

1. Project Objective

Design, develop, build, verify and deliver a complete, minimal, secure computing system for a specific ARM64 hardware platform.

The purpose of this experiment is to demonstrate that an autonomous AI engineering agent can translate human intent into a hardware-specific executable computing system without relying on a conventional general-purpose operating system or application framework.

All newly developed target-side software must be written in ARM64 assembly language.

The initial application will be a simple arithmetic calculator. The calculator itself is incidental; the principal deliverable is the complete computing stack.

2. Hardware Selection

Independently research and select a commercially available ARM64 development board costing no more than $100.

Selection criteria:

- Adequate board-specific emulation in QEMU.
- Compatibility with QEMU running under Termux on Android.
- Documented hardware architecture and boot sequence.
- Documented memory map and peripheral interfaces.
- Support for custom bare-metal software.
- Minimal dependence on proprietary firmware.
- Availability for subsequent physical hardware testing.

Verify the selected board against the QEMU machine configurations available on the target Android environment.

Document the board selection, price, purchase URL, technical specifications and rationale.

Do not require the user to purchase hardware during the initial development phase.

3. Computing Stack

Develop the following four-layer architecture.

Layer 1 — Virtual Hardware

Use QEMU to emulate the selected ARM64 development board.

The initial deployment environment is Android using Termux, without requiring a desktop computer, root access or a graphical desktop environment.

Layer 2 — Firmware and Bootloader

Implement the startup and boot functionality required by the selected board.

Use existing manufacturer firmware only where technically necessary. Clearly identify and document any such dependencies.

Implement all newly developed boot code in ARM64 assembly.

Layer 3 — Minimal Protected Kernel

Develop an application-specific, Linux-inspired kernel from scratch in ARM64 assembly.

Do not port an existing Linux kernel.

Include only functionality necessary to execute the calculator securely:

- Processor initialization.
- Exception handling.
- Memory initialization and protection.
- Privileged kernel execution.
- Unprivileged application execution.
- Essential system calls.
- Serial input and output.
- Application loading and termination.

Use hardware-enforced privilege separation and memory protection.

Do not include networking, multitasking, graphical interfaces, filesystems, package managers or other unnecessary operating-system functionality.

Every kernel component must be justified by an explicit application, security or hardware requirement.

Layer 4 — Calculator Application

Develop a simple interactive calculator entirely in ARM64 assembly.

Required operations:

- Addition.
- Subtraction.
- Multiplication.
- Integer division.

Support signed integers, basic input validation, overflow detection and division-by-zero handling.

Use a serial-console interface.

The calculator must execute in unprivileged mode and access hardware resources through authorized kernel interfaces.

Do not include AI models, AI inference or unrelated application features.

4. GitHub Repository

Create a new independent GitHub repository named:

"intent-to-silicon"

Suggested repository structure:

intent-to-silicon/
├── README.md
├── PRD.md
├── hardware/
├── firmware/
├── kernel/
├── applications/
│   └── calculator/
├── scripts/
├── tests/
├── docs/
├── build.sh
└── run.sh

Maintain complete source code, build instructions, architecture documentation and test results.

Use GitHub Releases to distribute compiled system images, required firmware, release manifests and checksums.

5. Automated Android Delivery

The user operates primarily from Android phones and tablets using Termux.

Do not require repetitive manual downloads, manual compilation or desktop computer access.

Provide a one-time installation procedure and a reusable launch script.

After initial installation, the user should only need to execute:

bash run.sh

The launch script must:

1. Detect the Android and Termux environment.
2. Verify that the necessary QEMU executable is available.
3. Check GitHub for the latest stable project release.
4. Compare the available release against the locally installed version.
5. Download updated artifacts only when necessary.
6. Verify artifact integrity using SHA-256 checksums.
7. Preserve the previous working release.
8. Launch QEMU using the correct board, firmware and system image configuration.
9. Display the installed project version.
10. Support offline execution of an existing verified release.
11. Provide a simple rollback mechanism.

Use atomic updates so an interrupted download cannot corrupt an existing working installation.

Clearly document the distinction between artifact integrity verification and publisher authentication.

The host-side build, deployment and testing scripts may use shell scripts and conventional development tools. The assembly-only requirement applies to newly developed software executing inside the emulated target system.

6. Testing and Verification

Anthropic Duet must perform automated testing before presenting a release to the user.

Do not delegate routine debugging or initial verification to the user.

6.1 Boot Verification

Verify that:

- QEMU starts using the selected machine configuration.
- Required firmware initializes correctly.
- The kernel boots successfully.
- Memory protection is enabled.
- The calculator starts in unprivileged mode.

6.2 Functional Verification

Automatically test representative calculator operations:

25 * 16       = 400
144 / 12      = 12
35 + 17       = 52
100 - 125     = -25
-12 * 8       = -96
0 + 0         = 0

Also verify:

- Division by zero.
- Invalid input.
- Integer overflow.
- Negative integer operations.
- Repeated calculations.
- Correct handling of input boundaries.

Document the supported integer range and division behavior.

6.3 Security Verification

Create a separate assembly-language security test application that deliberately attempts unauthorized operations.

Verify that:

- User-mode code cannot access protected kernel memory.
- User-mode code cannot execute privileged instructions.
- User-mode code cannot directly access protected peripheral registers.
- Invalid system calls are rejected.
- Application faults are handled safely by the kernel.
- A faulty application does not compromise kernel integrity.

Document the actual security mechanisms implemented and their limitations.

Do not claim comprehensive operating-system security based solely on these tests.

6.4 Delivery Verification

Test the following scenarios:

- First-time installation.
- Execution without an available update.
- Automatic download of a newer release.
- Rejection of corrupted artifacts.
- Interrupted downloads.
- Offline execution.
- Rollback to the previous release.

6.5 Performance Measurement

Record:

- Firmware binary size.
- Kernel binary size.
- Application binary size.
- Total system image size.
- Runtime memory footprint.
- Boot time.
- Calculator execution performance.
- Development time.
- AI agent resource consumption, where available.

Distinguish emulated performance from physical hardware performance.

7. Expected User Experience

After running the launch script, the user should see a serial-console interface resembling:

Intent to Silicon v0.1

Firmware initialized
Kernel initialized
Memory protection enabled
User application started

Assembly Calculator

> 25 * 16
400

> 144 / 12
12

> 35 + 17
52

>

The above is an illustrative interface, not a substitute for actual execution evidence.

8. Development Milestones

Milestone 1 — Hardware Selection

Research the hardware platform, verify QEMU compatibility and document the architecture.

Milestone 2 — Boot System

Develop and verify firmware integration and assembly startup code.

Milestone 3 — Protected Kernel

Implement and verify minimal kernel functionality, privilege separation and memory protection.

Milestone 4 — Calculator

Implement the assembly calculator and integrate it with the kernel.

Milestone 5 — Automated Testing

Complete boot, functional, security and delivery testing.

Milestone 6 — GitHub Release

Publish the complete repository, compiled artifacts, automated launch script, documentation and test report.

Milestone 7 — Android Acceptance Testing

Provide the user with the exact copy-paste commands required to execute the system on an Android phone or tablet.

Collect actual execution results from the user's device and resolve any compatibility issues.

9. Acceptance Criteria

The project is considered complete when:

- A complete bootable computing system has been delivered.
- All newly developed target-side software is written in ARM64 assembly.
- The system boots successfully in QEMU.
- The calculator produces correct results.
- Hardware-enforced application isolation is demonstrated.
- Automated functional and security tests pass.
- The system can be launched on Android through Termux.
- Updates require no repetitive manual download commands.
- The complete system can be reproduced from the repository.
- The user successfully verifies execution on an Android device.

Publish a verified GitHub release tagged "v0.1" after acceptance testing.

Physical hardware deployment is reserved for the subsequent development phase.

10. Engineering Principles

Application requirements determine the operating-system functionality.

Hardware capabilities determine the implementation.

Security is an explicit architectural requirement.

No unnecessary software components should be included.

Do not substitute simulated results, mock interfaces or fabricated test reports for actual execution.

If a requirement is technically infeasible, document the blocker and propose alternatives before changing the project scope.

If Anthropic Duet's development environment does not support QEMU execution, explicitly disclose this limitation and establish an alternative verification workflow.

The governing principle is:

Human intent → Hardware selection → Minimal software architecture → Assembly implementation → Verified binary → Automated delivery → Execution.
```
