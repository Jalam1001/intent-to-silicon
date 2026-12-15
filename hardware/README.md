# Hardware: Raspberry Pi 3 Model B

**Status: not tested on a physical board.** Everything here is prepared from documentation
and from the QEMU model. Running on a real Pi 3 is a separate acceptance milestone; until it
has been done, nothing in this file is a claim that the hardware works.

## Board

- **Board:** Raspberry Pi 3 Model B
- **SoC:** Broadcom BCM2837, four 64-bit ARM Cortex-A53 cores (ARMv8-A) at 1.2 GHz
- **Memory:** 1 GB LPDDR2, shared with the VideoCore GPU
- **Console used here:** PL011 UART0 on GPIO14 (TX, header pin 8) and GPIO15 (RX, pin 10), 115200 8N1
- **Price:** $35 at Adafruit, product 3055 (https://www.adafruit.com/product/3055),
  seen in stock in October 2026. Raspberry Pi says the Pi 3 Model B stays in production
  until at least January 2028. Not needed for v0.1.
- **QEMU machine:** `raspi3b`, present in QEMU 11.1.4 (the version Termux ships).

Why this board: on 2026-12-14 the only 64-bit ARM single-board computers with their own
QEMU machine were the Raspberry Pi 3A+, 3B and 4B. QEMU's Allwinner machines are 32-bit
only and it has no Rockchip machines. The 3B was picked over the 4B because QEMU's
`raspi4b` lacks devices (PCIe, GENET Ethernet) and the BCM2837 is better documented.

## How a physical Pi 3 boots

The Pi 3 does not start on its ARM cores. Its VideoCore IV GPU starts first and runs
closed firmware that prepares the machine for the ARM cores:

1. **GPU boot ROM** (inside the SoC) looks for a FAT partition on the SD card and loads
   `bootcode.bin` into the GPU's L2 cache.
2. **`bootcode.bin`** brings up SDRAM and loads `start.elf` (with `fixup.dat`, which tells
   it how memory is split between the GPU and the ARM cores).
3. **`start.elf`** reads `config.txt`, sets up clocks, the UART clock and pin functions,
   loads the kernel file named by `kernel=` to its load address (0x80000 for a 64-bit
   kernel) and a small built-in **Arm stub** at address 0. A device tree blob is normally
   loaded too; our system ignores it.
4. **The Arm stub** runs on all four cores. On core 0 it drops from EL3 to EL2 and jumps to
   0x80000 with the MMU and caches off. Cores 1-3 wait in a loop (WFE) until an address is
   written to the spin table at 0xD8/0xE0/0xE8.
5. **Our `system.img`** takes over at 0x80000, exactly as under QEMU from there on.

Under QEMU, `-kernel system.img` replaces steps 1-4: QEMU loads the image at 0x80000,
puts cores 1-3 on the same spin table and starts core 0 at EL2. That is why no firmware
files are needed in QEMU.

### Processor state at our entry point

Expected from the documentation and QEMU's model (not yet observed on hardware):
AArch64, EL2 (our boot code also accepts EL3 or EL1), MMU off, data and instruction
caches off, interrupts masked, core 0 only, x0 holding the device-tree address (unused).
Our boot code sets every system register it relies on rather than trusting the firmware's
values: SCTLR_EL1, HCR_EL2, CPTR_EL2, CNTHCTL_EL2, then MAIR, TCR, TTBR0 and VBAR in the
kernel. It parks any core other than 0 that reaches `_start`.

### Physical memory

The firmware gives the ARM cores the bottom of RAM (1 GB minus the share it keeps for
the GPU). Our system uses 124 KiB between 0x80000 and 0x400000, plus the
peripheral window at 0x3F000000, which is not RAM. Nothing above 0x600000 is mapped.
The first 512 KiB below 0x80000 hold the Arm stub and spin table; we leave them unmapped.
Our kernel zeroes its own variables, stack and page tables at boot; it does not assume
RAM was cleared.

### UART

`uart_init` itself sets GPIO14/15 to ALT0 (PL011 TXD0/RXD0), turns off their pull
resistors and programs the PL011 for 115200 8N1 assuming a 48 MHz reference clock. On a
Pi 3 the PL011 is normally connected to Bluetooth; `dtoverlay=disable-bt` gives it back to
GPIO14/15, and `enable_uart=1` makes the firmware set the UART up. QEMU does not model the
baud rate, so the divisor has only been checked by arithmetic (48 MHz / (16 x 115200) =
26.04, so IBRD 26, FBRD 3).

## The deployment package

`scripts/make_sdcard.sh` builds `pi3-sdcard-v<version>.zip`, which is attached to each
release. Unzipped, its `pi3-sdcard/` folder holds everything that goes on the SD card:

| File | Source | Bytes | Purpose |
|---|---|---:|---|
| `bootcode.bin` | Raspberry Pi firmware 1.20250430 | 52,476 | GPU second-stage loader |
| `start.elf` | Raspberry Pi firmware 1.20250430 | 2,988,128 | GPU firmware: reads config.txt, loads our image |
| `fixup.dat` | Raspberry Pi firmware 1.20250430 | 7,325 | GPU/ARM memory split |
| `LICENCE.broadcom` | Raspberry Pi firmware 1.20250430 | 1,594 | licence the firmware is redistributed under |
| `config.txt` | this repository, `hardware/pi3-sdcard/` | ~800 | 64-bit mode, our image, UART |
| `system.img` | this release | 13,824 | our whole system |
| `README.txt` | this repository | ~1,500 | wiring and steps |
| `SHA256SUMS` | generated | | checksums of the files above |

For scale: the closed GPU firmware the Pi needs is about 220 times larger than our
entire system.

**Firmware source and licence.** The three firmware files come from the official
repository https://github.com/raspberrypi/firmware, tag `1.20250430`, directory `boot/`.
`hardware/fetch_firmware.sh` downloads them and checks each against a SHA-256 recorded in
the script, refusing any file that differs. Their licence (`LICENCE.broadcom`) permits
redistribution in binary form, unmodified, for use with a Raspberry Pi, provided the
licence text is included, which the package does. You can also run
`hardware/fetch_firmware.sh DIR` yourself to get the same files straight from Raspberry Pi.

### config.txt

```
arm_64bit=1            start the ARM cores in AArch64 state (default is 0 on a Pi 3)
kernel=system.img      load our file instead of kernel7.img
kernel_address=0x80000 load address our image is linked for (also the 64-bit default)
enable_uart=1          serial console on GPIO14/15
dtoverlay=disable-bt   PL011 to GPIO14/15 instead of Bluetooth
init_uart_clock=48000000  48 MHz UART clock, which our baud divisor assumes
disable_splash=1       no rainbow screen
```

`arm_64bit`, `kernel`, `enable_uart`, `disable_splash` and the `disable-bt` overlay are in
Raspberry Pi's current config.txt documentation. `kernel_address` and `init_uart_clock` are
older options that no longer appear there; both only restate what we expect the firmware's
defaults to be, so if it ignores them nothing should change. This is one of the things
the hardware test has to confirm.

## Steps for the hardware milestone

1. Format a microSD card as FAT32 (MBR, one partition). Most new cards already are.
2. Download `pi3-sdcard-v<version>.zip` from the release and copy the files in its
   `pi3-sdcard/` folder to the root of the card.
3. Wire a **3.3 V** USB serial adapter: Pi pin 6 (GND) to adapter GND, pin 8 (GPIO14, TX)
   to adapter RX, pin 10 (GPIO15, RX) to adapter TX.
4. Open the port at 115200 8N1 (for example `picocom -b 115200 /dev/ttyUSB0`), then power the Pi.
5. Expected: the same banner and calculator prompt as in QEMU. `exit` halts the board.

## Differences between QEMU and the physical board

| Area | QEMU `raspi3b` | Physical Pi 3 | Effect on us |
|---|---|---|---|
| Who loads system.img | QEMU (`-kernel`) | GPU firmware from the SD card | needs the firmware files and config.txt |
| Entry state | core 0 at EL2, MMU off | same, set by the Arm stub (expected) | none expected |
| Secondary cores | QEMU's spin table | firmware stub's spin table | none: we never wake them |
| Caches | not modelled | real; data may sit in cache | the kernel cleans page tables to memory and invalidates the TLB before turning the MMU on, and cleans the copied app to the point of unification before running it |
| Memory ordering, timing | simplified | real | busy-wait delays in `uart_init` are cycle counts, generous for 1.2 GHz |
| UART baud rate | not modelled | depends on the 48 MHz clock | wrong clock means garbled text |
| Alignment checks | QEMU's TCG does not check SP alignment | hardware does | our code keeps SP 16-byte aligned |
| Halt | power-manager write ends QEMU | the firmware stops the board via the watchdog (as Linux poweroff does) | board appears off; power-cycle to restart |
| Device tree | not passed with `-kernel` here | passed in x0 | ignored |

## Not yet verified (open items for the hardware milestone)

- That the image boots at all on a physical Pi 3 with this firmware version.
- That the firmware honours `kernel_address` and `init_uart_clock`, or that its defaults match.
- Correct baud rate and wiring on real hardware.
- Behaviour with real caches, and timing of boot and calculations on the Cortex-A53.
- That the halt sequence leaves the board in a safe stopped state.
