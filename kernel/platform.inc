// platform.inc - hardware constants for the Raspberry Pi 3 Model B (BCM2837)
// and the fixed memory layout used by the Intent to Silicon kernel.
// Sources: BCM2835 ARM Peripherals datasheet (peripheral bus address 0x7E...
// maps to ARM physical 0x3F... on BCM2837), ARM PL011 TRM, QEMU hw/arm/raspi.c.

// ---- Peripherals (ARM physical addresses) ----
.equ PERIPH_BASE,      0x3F000000
.equ PERIPH_END,       0x40000000

.equ PM_BASE,          0x3F100000      // power management / watchdog
.equ PM_RSTC,          0x1C
.equ PM_RSTS,          0x20
.equ PM_WDOG,          0x24
.equ PM_PASSWORD,      0x5A000000

.equ GPIO_BASE,        0x3F200000
.equ GPFSEL1,          0x04
.equ GPPUD,            0x94
.equ GPPUDCLK0,        0x98

.equ UART0_BASE,       0x3F201000      // PL011 UART0
.equ UART_DR,          0x00
.equ UART_FR,          0x18
.equ UART_IBRD,        0x24
.equ UART_FBRD,        0x28
.equ UART_LCRH,        0x2C
.equ UART_CR,          0x30
.equ UART_IMSC,        0x38
.equ UART_ICR,         0x44

// ---- Fixed memory layout (identity mapped, VA == PA) ----
// 0x00000000-0x0007FFFF  unmapped (firmware spin table lives here)
// 0x00080000-0x000FFFFF  kernel text + rodata (+ embedded application image)
// 0x00100000-0x001DFFFF  kernel .bss (canary first)
// 0x001E0000             kernel stack guard page (unmapped)
// 0x001E1000-0x001E4FFF  kernel stack (16 KiB)
// 0x001F0000-0x001F3FFF  translation tables (read-only once the MMU is on)
// 0x00200000-0x003FFFFF  user region (application RX, RW, stack)
// 0x00400000-0x005FFFFF  kernel-only alias of the user region (loader)
// 0x3F000000-0x3FFFFFFF  peripherals, kernel-only device memory
.equ KERNEL_BASE,      0x80000
.equ USER_BASE,        0x200000
.equ USER_LIMIT,       0x400000
.equ USER_STACK_BASE,  0x3F0000
.equ USER_STACK_TOP,   0x400000
.equ USER_GUARD,       0x3EF000        // unmapped page below the user stack
.equ USER_ALIAS,       0x400000        // kernel alias VA of USER_BASE
.equ USER_ALIAS_DELTA, 0x200000        // alias VA = user VA + delta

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

// ---- Exception frame layout (bytes) ----
.equ FRAME_SIZE,       272
.equ FRAME_X8,         64
.equ FRAME_X30,        240
.equ FRAME_SP_EL0,     248
.equ FRAME_ELR,        256
.equ FRAME_SPSR,       264

// ---- Timer (v0.4) ----
// The ARM generic timer's EL1 virtual timer (CNTV) ticks while the
// application runs at EL0. On the BCM2837 its interrupt goes through the
// BCM2836-style local interrupt controller at 0x40000000 (QEMU
// hw/intc/bcm2836_control.c, BCM2836 "ARM Quad A7 core" document).
.equ LOCAL_BASE,       0x40000000
.equ LOCAL_TIMER_CNTL0, 0x40           // core 0 timer interrupt control
.equ LOCAL_CNTV_IRQ,   (1 << 3)        // nCNTVIRQ -> IRQ on core 0
.equ CNTFRQ_DEFAULT,   19200000        // BCM2837 crystal, if CNTFRQ_EL0 is 0
.equ TICK_HZ,          100             // 10 ms tick
.equ RUN_LIMIT_S,      5               // seconds at EL0 without a system call
.equ RUN_LIMIT_TICKS,  (TICK_HZ * RUN_LIMIT_S)

// ---- Language model support (v0.5, assembled only with --defsym I2S_LLM=1) ----
// The model file is loaded by QEMU (-device loader) or the Pi firmware
// (config.txt initramfs) at MODEL_BASE before the kernel starts. The kernel
// checks its header and checksum, then maps it read-only and non-executable
// for the application. The arena is the application's working memory
// (KV cache, activations), read-write and non-executable, zeroed at each load.
.equ MODEL_BASE,       0x08000000      // 128 MiB
.equ MODEL_MAX,        0x18000000      // up to 384 MiB of model file
.equ ARENA_BASE,       0x20000000      // 512 MiB
.equ ARENA_SIZE,       0x04000000      // 64 MiB
.equ MODEL_MAGIC,      0x31304C444D533249   // "I2SMDL01" little endian
.equ MODEL_HDR_SIZE,   128
.equ MH_SIZE,          8               // total file size, bytes
.equ MH_CKPT_OFF,      16
.equ MH_CKPT_SIZE,     24
.equ MH_TOK_OFF,       32
.equ MH_TOK_SIZE,      40
.equ MH_HASH,          48              // FNV-1a over 64-bit words of [128, size)
.equ MH_NAME,          64              // 32 bytes, NUL padded
.equ APPF_FP,          2               // application uses FP/SIMD
.equ APPF_MODEL,       4               // application uses the model and arena
.equ SYS_I2S_MODEL,    500             // -> x0 model, x1 size, x2 arena, x3 arena size
.equ SYS_I2S_TICKS,    501             // -> x0 CNTVCT_EL0, x1 CNTFRQ_EL0
