# Intent to Silicon

## From Human Intent to Hardware-Specific Computing

**An open engineering research project by Javed Alam, implemented with Anthropic Claude (Duet).**

What if the software infrastructure of a computer were determined by what a person wanted to accomplish, rather than by the requirements of a general-purpose operating system?

Intent to Silicon investigates this question through AI-assisted engineering. A person specifies an application, its target hardware and its constraints. An AI engineering agent designs, implements and tests a computing environment specifically for that purpose. Instead of beginning with an existing operating system and adding an application, the project begins with the application requirements and generates the infrastructure needed to execute them.

The objective is not to eliminate every abstraction or to replace all existing software with assembly. It is to investigate how much of the conventional computing stack can be removed when the application and hardware are known in advance.

## Experimental Results

The current documented release, v0.3 (December 15, 2026), implements protected calculator environments for three hardware targets across two instruction-set architectures.

| Target | Architecture | Guest binary | Reported checks passed |
|---|---|---:|---:|
| Raspberry Pi 3 Model B | ARM64 | 13,824 bytes | 148 |
| Kendryte K230 | RISC-V | 15,904 bytes | 121 |
| Orange Pi Zero 2 (H616) | ARM64 | 18,432 bytes | 113 |

Each environment includes boot code, a small protected kernel and an application executing at reduced privilege. The Raspberry Pi implementation provides integer arithmetic; the other two provide floating-point calculators with interactive terminal interfaces.

These measurements describe guest binaries, not the complete development environment or emulator. The H616 BOOT0 binary is packaged in a 65,536-byte SD-card image. All three targets have been tested in QEMU; physical-board validation remains outstanding. The reported checks provide evidence for the tested behaviors, not a guarantee of comprehensive security or correctness.

The third experiment also demonstrates a broader engineering capability. When an appropriate QEMU machine was unavailable for the Orange Pi Zero 2, Duet extended QEMU using existing components and hardware documentation. The resulting partial board model enabled development and testing of the calculator environment. It is not a complete hardware emulator and does not establish physical compatibility.

[Download releases](https://github.com/Jalam1001/intent-to-silicon/releases) · [Project website](https://jalam1001.github.io/intent-to-silicon/) · [Source repository](https://github.com/Jalam1001/intent-to-silicon)

## Architectural Vision

### Computational Minimalism

Conventional computing platforms support many applications through reusable layers of software. This generality is valuable, but a dedicated device may not need all of those layers. Intent to Silicon explores application-specific alternatives: retain the mechanisms needed for functionality, protection and reliability while avoiding unnecessary infrastructure. Smaller binaries and fewer dependencies are measurable objectives; improvements in energy consumption and physical performance require separate experiments.

### Hardware-Specific Synthesis

AI-assisted engineering changes the economics of developing specialized software. Rather than requiring a human developer to manually implement every hardware-specific component, an agent can generate code, construct tests, investigate failures and revise the implementation under human direction. Assembly is the experimental choice in the present releases, not a requirement for every future system. Higher-level languages and reusable components remain appropriate when they better satisfy the requirements.

### Just-in-Time Application Delivery (JITAD)

The longer-term objective is to generate and deliver an application together with its required runtime infrastructure when needed. Human intent and hardware capabilities become inputs to an engineering process that produces a deployable system. Requirements, implementation, verification and delivery form an iterative workflow, with human approval and documented evidence governing progression. The current releases demonstrate parts of this workflow, not unrestricted automatic synthesis for arbitrary applications or hardware.

```text
Human intent + target hardware + constraints
                     |
                     v
         AI-assisted system design
                     |
                     v
       Boot code + kernel + application
                     |
                     v
         Build, test and evaluate
                     |
          Revise or approve release
                     |
                     v
          Hardware-specific delivery
```

### Affordable AIoT and Personal Computing

A dedicated computing environment can be designed around a narrowly defined task and an inexpensive device. This creates a research opportunity for personal instruments, educational devices, embedded systems and local intelligent assistants. Smartphones can also serve as accessible development and emulation laboratories, as demonstrated by the project's Android/Termux workflow. The goal is to make experimentation and ownership more accessible, while measuring the actual cost, resource requirements and reliability of each implementation.

## Two Complementary Paths Toward Distributed Intelligence

Intent to Silicon is complemented by [ASM Chat](https://jalam1001.github.io/llm-asm-android/), an independently developed project by Javed Alam and GrokBot using jpr5's open-source llm.asm inference engine.

ASM Chat approaches computational minimalism from the application side. It executes a small language model locally on an Android phone using an assembly inference engine, avoiding several conventional machine-learning runtime dependencies. Its native implementation still depends on Android and the underlying operating system; its browser implementation uses llama.cpp compiled to WebAssembly.

Intent to Silicon approaches the same problem from the hardware side. It generates the boot stage, protected kernel and application for a specific target, without a general-purpose guest operating system.

The projects suggest a possible convergence: a hardware-specific computing environment that includes a local AI inference engine and model, with only the infrastructure required for its intended task. A future experimental milestone is to boot a small language model directly on an affordable physical board without a general-purpose operating system. This has not been demonstrated by the current Intent to Silicon releases.

The larger objective is distributed intelligence: computational capability residing on independently owned devices rather than depending exclusively on centralized services. This is a complementary architecture, not a claim that cloud computing will become unnecessary. Its intellectual foundation is discussed in [Beyond the Computing Pyramid: The Emerging Age of Distributed Intelligence](https://jalam1001.github.io/bio/articles/beyond-the-computing-pyramid/).

## Open Engineering and Verification

The project publishes its requirements, source code, build procedures, test results, release artifacts and known limitations so that others can examine and reproduce its work. Javed Alam establishes the research direction, specifies requirements and evaluates progress. Anthropic Claude (Duet) performs AI-assisted design, implementation, testing and documentation under his direction. Human oversight and reproducible evidence remain essential.

The technical documentation below records the actual implementations, delivery procedures and experimental evidence. Future improvements should build on that record rather than obscure the distinction between demonstrated results and research objectives.
