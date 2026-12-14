# Hardware: Raspberry Pi 3 Model B

v0.1 runs only in QEMU. No board needs to be bought. This file records the board the
system is written for, so that a later version can be tried on real hardware.

## Board

- **Board:** Raspberry Pi 3 Model B
- **SoC:** Broadcom BCM2837, four 64-bit ARM Cortex-A53 cores (ARMv8-A) at 1.2 GHz
- **Memory:** 1 GB LPDDR2
- **Console used here:** PL011 UART0 on GPIO14 (TX) and GPIO15 (RX), 115200 8N1
- **Price:** $35 at Adafruit, product 3055
  (https://www.adafruit.com/product/3055), seen in stock in October 2026.
  Raspberry Pi says the Pi 3 Model B stays in production until at least January 2028.
- **QEMU machine:** `raspi3b` (board-specific: BCM2837 peripherals at 0x3F000000,
  PL011, GPIO, power manager, mailbox), present in QEMU 11.1.4, the version Termux ships.

## Why this board

The PRD asks for a 64-bit ARM board under $100 with board-specific QEMU emulation that
works under Termux. On 2026-12-14 the QEMU 11.1.4 machine list was checked (built from
the same source Termux packages): the only 64-bit ARM single-board computers with their
own QEMU machine are the Raspberry Pi 3A+, 3B and 4B. The other aarch64 machines are
professional evaluation kits (NXP i.MX8M EVKs, Xilinx ZCU102, Nuvoton and Aspeed
server-management boards) or generic virtual boards (`virt`, `sbsa-ref`) that are not
real hardware. QEMU's Allwinner machines (`orangepi-pc`, `bpim2u`,
`cubieboard`) are all 32-bit only, and QEMU has no Rockchip machines.

The Pi 3B was picked over the 4B because QEMU's `raspi4b` lacks some devices (its own
documentation lists PCIe and the GENET Ethernet controller as missing) and the Pi 3's
BCM2837 is the better documented of the two, through the BCM2835 peripherals datasheet.

Documentation used: the BCM2835 ARM Peripherals datasheet (on the BCM2837 the
peripheral bus address 0x7E000000 appears at ARM physical 0x3F000000), the ARM PL011
Technical Reference Manual, the ARMv8-A Architecture Reference Manual, and QEMU's
`hw/arm/raspi.c` and `hw/arm/bcm2836.c`.

## What a real SD card would need (untested)

Nothing below has been tried on a physical board. It is the expected path, written down
so that a later version can test it.

1. A FAT32 SD card with the Raspberry Pi's closed boot firmware from
   https://github.com/raspberrypi/firmware (`boot/` directory): `bootcode.bin`,
   `start.elf`, `fixup.dat`. These are Broadcom/Raspberry Pi binaries; we cannot replace
   them, because the BCM2837's GPU starts first and runs them before any ARM core runs.
   This is the one firmware dependency, and it exists only on real hardware.
2. `system.img` from the release, copied to the card unchanged.
3. A `config.txt`:

   ```
   arm_64bit=1
   kernel=system.img
   kernel_address=0x80000
   enable_uart=1
   dtoverlay=disable-bt
   init_uart_clock=48000000
   ```

   `dtoverlay=disable-bt` connects the PL011 UART to GPIO14/15 instead of Bluetooth;
   `init_uart_clock` fixes the 48 MHz clock our baud-rate divisor assumes.
4. A 3.3 V USB serial adapter on GPIO14/15 and ground, at 115200 8N1.

Things that may differ on hardware and are untested: the firmware leaves cores 1-3 in its
own spin loop (our boot code also parks any core that reaches it); caches and the TLB
start in an unknown state (the kernel cleans its page tables to memory before enabling
the MMU); "System halted" uses the power manager's halt mechanism, as Linux does for
poweroff on the Pi, which under QEMU ends the emulator.
