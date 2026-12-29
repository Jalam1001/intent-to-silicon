// platform.inc - hardware constants for the Orange Pi Zero 2 (Allwinner H616)
// and the fixed memory layout used by the Intent to Silicon kernel.
// Sources: Allwinner H616 User Manual v1.0 (memory map 3.1, CCU 3.3.5,
// GPIO 9.7, TIMER/WDOG 3.12, UART 9.2), Linux sun50i-h616.dtsi, U-Boot
// arch/arm/include/asm/arch-sunxi (cpu_sun50i_h6.h, boot0.h).
// Everything runs from on-chip SRAM: SRAM A1 (0x20000, 32 KiB) followed by
// SRAM C (0x28000, 192 KiB), one contiguous 224 KiB block. DRAM is not used,
// so no DRAM controller set-up is needed.

// ---- Peripherals ----
.equ CCU_BASE,         0x03001000
.equ CCU_UART_BGR,     0x90C           // bit 0 UART0 gating, bit 16 UART0 reset
.equ GPIO_BASE,        0x0300B000
.equ GPIO_PH_CFG0,     0xFC            // PH0 bits 2:0, PH1 bits 6:4 (2 = UART0)
.equ WDOG_BASE,        0x030090A0      // watchdog inside the TIMER block
.equ WDOG_CTRL,        0x10
.equ WDOG_CFG,         0x14            // 1 = reset the whole system
.equ WDOG_MODE,        0x18            // bit 0 enable, bits 7:4 interval (0 = 0.5 s)
.equ UART0_BASE,       0x05000000      // 16550 compatible, registers 4 bytes apart
.equ UART_THR,         0x00            // also RBR, and DLL when LCR.DLAB = 1
.equ UART_DLH,         0x04            // also IER
.equ UART_IER,         0x04
.equ UART_FCR,         0x08
.equ UART_LCR,         0x0C
.equ UART_MCR,         0x10
.equ UART_LSR,         0x14
.equ LSR_DR,           0               // bit numbers
.equ LSR_THRE,         5
.equ LSR_TEMT,         6
.equ UART_DIVISOR,     13              // 24 MHz APB2 / (16 * 115200)
.equ DEV_BLOCK_A,      0x03000000      // 2 MiB device block: CCU, TIMER, GPIO
.equ DEV_BLOCK_B,      0x05000000      // 2 MiB device block: UART0-5
.equ CNTFRQ_HZ,        24000000        // 24 MHz system counter

// ---- Fixed memory layout (identity mapped, VA == PA) ----
// 0x00000000-0x0001FFFF  unmapped (boot ROM)
// 0x00020000-0x0002BFFF  BOOT0 image: eGON header, boot stage, kernel text,
//                        rodata with the embedded application (48 KiB max)
// 0x0002C000-0x0002CFFF  kernel .bss (canary first)
// 0x0002D000             kernel stack guard page (unmapped)
// 0x0002E000-0x0002FFFF  kernel stack (8 KiB)
// 0x00030000-0x00032FFF  translation tables L1, L2, L3 (read-only once live)
// 0x00033000             unmapped gap
// 0x00034000-0x0004EFFF  user region: application RX then RW
// 0x0004F000             user stack guard page (unmapped)
// 0x00050000-0x00057FFF  user stack (32 KiB)
// 0x00134000-0x00157FFF  kernel-only alias of the user region (loader)
// 0x03000000, 0x05000000 2 MiB device blocks, kernel only
.equ KERNEL_BASE,      0x20000
.equ USER_BASE,        0x34000
.equ USER_LIMIT,       0x58000
.equ USER_STACK_BASE,  0x50000
.equ USER_STACK_TOP,   0x58000
.equ USER_GUARD,       0x4F000         // unmapped page below the user stack
.equ USER_ALIAS_DELTA, 0x100000        // alias VA = user VA + delta
.equ USER_ALIAS,       USER_BASE + USER_ALIAS_DELTA

// ---- Application image header ----
.equ APP_MAGIC_LO,     0x3130505041533249   // "I2SAPP01" little endian
.equ APPH_ENTRY,       8
.equ APPH_RX_SIZE,     16
.equ APPH_RW_FILESZ,   24
.equ APPH_RW_MEMSZ,    32
.equ APPH_FLAGS,       40
.equ APPH_NAME,        48
.equ APPH_SIZE,        64
.equ APPF_RESTART,     1               // restart the app after a fault
.equ MAX_RUNS,         64              // restarts per boot, then halt (stops a crash loop)

// ---- System call numbers (Linux AArch64 numbering) ----
.equ SYS_READ,         63
.equ SYS_WRITE,        64
.equ SYS_EXIT,         93
.equ ENOSYS,           38
.equ EFAULT,           14
.equ EBADF,            9
.equ IO_MAX,           4096            // largest single read/write

// ---- Exception frame layout (bytes) ----
.equ FRAME_SIZE,       272
.equ FRAME_X8,         64
.equ FRAME_X30,        240
.equ FRAME_SP_EL0,     248
.equ FRAME_ELR,        256
.equ FRAME_SPSR,       264

// ---- Timer (v0.4) ----
// The EL1 virtual timer's interrupt is private peripheral interrupt 11
// (GIC interrupt ID 27) of the GIC-400 (sun50i-h616.dtsi "arm,armv8-timer",
// ARM GIC-400 TRM, GICv2 architecture specification).
.equ GICD_BASE,        0x03021000      // distributor
.equ GICD_CTLR,        0x000
.equ GICD_IGROUPR0,    0x080           // banked per core: SGIs and PPIs
.equ GICD_ISENABLER0,  0x100
.equ GICD_IPRIORITYR,  0x400
.equ GICC_BASE,        0x03022000      // CPU interface
.equ GICC_CTLR,        0x000
.equ GICC_PMR,         0x004
.equ GICC_IAR,         0x00C
.equ GICC_EOIR,        0x010
.equ GIC_SPURIOUS,     1023
.equ TIMER_INTID,      27              // PPI 11: EL1 virtual timer
.equ TICK_HZ,          100             // 10 ms tick
.equ RUN_LIMIT_S,      5               // seconds at EL0 without a system call
.equ RUN_LIMIT_TICKS,  (TICK_HZ * RUN_LIMIT_S)
.equ TICK_STEPS,       (CNTFRQ_HZ / TICK_HZ)   // counter steps per tick
.if RUN_LIMIT_S > 9
.error "RUN_LIMIT_S is printed as one digit"
.endif
