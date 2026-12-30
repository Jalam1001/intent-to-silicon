# platform.inc - Kendryte K230 (QEMU "k230" machine) constants shared by the
# M-mode boot stage and the S-mode kernel. Values from QEMU 11.1.4
# hw/riscv/k230.c, include/hw/watchdog/k230_wdt.h and the RISC-V privileged spec.

# ---- memory map (physical) ----
.equ DDR_BASE,          0x00000000      # 2 GiB DDR, image loaded here by -bios
.equ BOOT_STACK_TOP,    0x00001000      # M-mode stack: top of the boot region
.equ KERNEL_BASE,       0x00001000      # S-mode kernel entry (the page after the boot region)
.equ USER_PHYS_BASE,    0x00100000      # physical pages handed to the application
.equ USER_PHYS_END,     0x00200000
.equ RAM_WINDOW_SIZE,   0x00200000      # what PMP opens to S/U-mode (2 MiB)
.equ UART0_BASE,        0x91400000      # DesignWare 16550, registers 4 bytes apart
.equ WDT0_BASE,         0x91106000      # DesignWare watchdog
.equ CLINT_BASE,        0xF04000000

# ---- 16550 UART (reg-shift 2) ----
.equ UART_RBR,  0x00
.equ UART_THR,  0x00
.equ UART_DLL,  0x00
.equ UART_IER,  0x04
.equ UART_DLM,  0x04
.equ UART_FCR,  0x08
.equ UART_LCR,  0x0C
.equ UART_MCR,  0x10
.equ UART_LSR,  0x14
.equ LSR_DR,    0x01
.equ LSR_THRE,  0x20

# ---- watchdog ----
.equ WDT_CR,    0x00
.equ WDT_TORR,  0x04
.equ WDT_CRR,   0x0C

# ---- SBI (the one call the boot stage implements) ----
.equ SBI_EXT_SRST,      0x53525354      # "SRST" system reset extension
.equ SBI_ERR_NOT_SUPPORTED, -2

# ---- user address space (virtual) ----
.equ USER_BASE,         0x40000000      # application code starts here
.equ USER_STACK_TOP,    0x40100000
.equ USER_STACK_PAGES,  4
.equ USER_MAX_PAGES,    200             # code + data pages, stack excluded

# ---- page table entry bits (Sv39) ----
.equ PTE_V, 0x01
.equ PTE_R, 0x02
.equ PTE_W, 0x04
.equ PTE_X, 0x08
.equ PTE_U, 0x10
.equ PTE_G, 0x20
.equ PTE_A, 0x40
.equ PTE_D, 0x80
.equ SATP_SV39, 8

# ---- CSR bits ----
.equ SSTATUS_SPP,   0x100
.equ SSTATUS_SPIE,  0x20
.equ SSTATUS_SUM,   0x40000
.equ SSTATUS_FS_INITIAL, 0x2000
.equ SSTATUS_FS_MASK,    0x6000

# ---- system calls (Linux RISC-V numbers) ----
.equ SYS_READ,      63
.equ SYS_WRITE,     64
.equ SYS_EXIT,      93
.equ EBADF,         9
.equ EFAULT,        14
.equ EINVAL,        22
.equ ENOSYS,        38
.equ IO_MAX,        4096                # largest single read or write

# ---- application header (64 bytes, see applications/lib/app.inc) ----
.equ APPH_MAGIC,    0
.equ APPH_ENTRY,    8
.equ APPH_RX_SIZE,  16
.equ APPH_RW_FILESZ, 24
.equ APPH_RW_MEMSZ, 32
.equ APPH_FLAGS,    40
.equ APPH_NAME,     48
.equ APPF_RESTART,  1                   # restart the app after a fault

# ---- boot stage region ----
# The M-mode boot stage owns the first BOOT_SIZE bytes of DDR. PMP entry 0
# denies S- and U-mode every access to it; its M-mode stack is at the top.
# It is one whole 4 KiB page, so no page holds both boot stage and kernel:
# QEMU cannot cache translations for a page that PMP splits, and code in
# such a page runs many times slower under emulation.
.equ BOOT_SIZE,         0x1000
.equ KCANARY_ADDR,      0x00010000      # first word of kernel .bss (fixed)

# ---- timer (v0.4) ----
# The supervisor timer of the Sstc extension (stimecmp CSR, RISC-V privileged
# spec 1.12 + Sstc 1.0; QEMU's thead-c908 CPU enables Sstc) interrupts the
# application every 10 ms. The time CSR counts at 10 MHz in QEMU's k230
# machine (RISCV_ACLINT_DEFAULT_TIMEBASE_FREQ).
.equ CSR_STIMECMP,  0x14D
.equ CSR_MENVCFG,   0x30A
.equ SIE_STIE,      0x20
.equ IRQ_S_TIMER,   0x8000000000000005  # scause: interrupt, code 5
.equ TIME_HZ,       10000000
.equ TICK_HZ,       100                 # 10 ms tick
.equ TICK_STEPS,    TIME_HZ / TICK_HZ
.equ RUN_LIMIT_S,   5                   # seconds in U-mode without a system call
.equ RUN_LIMIT_TICKS, TICK_HZ * RUN_LIMIT_S

# ---- v0.7: language model chat (only in images built with I2S_LLM) ----
# QEMU's loader puts the model file (GGUF, as downloaded from Hugging Face) at
# MODEL_FILE_PA and its size as a 64-bit word at MODEL_INFO_PA. PMP opens the
# 1 GiB model region read-only and the 256 MiB working memory (arena)
# read-write to S/U-mode; the kernel maps them for an app that declares
# APPF_MODEL: the model as one 1 GiB page R-- U at MODEL_VA, the arena as
# 2 MiB pages RW- U at ARENA_VA, neither executable.
.equ MODEL_INFO_PA,  0x40000000
.equ MODEL_FILE_PA,  0x40001000
.equ MODEL_REGION,   0x40000000
.equ MODEL_MAX,      0x3FFFF000         # largest model file (1 GiB minus the info page)
.equ MODEL_VA,       0xC0000000
.equ MODEL_FILE_VA,  0xC0001000
.equ ARENA_PA,       0x30000000
.equ ARENA_SIZE,     0x10000000         # 256 MiB
.equ ARENA_VA,       0x100000000
.equ SYS_I2S_MODEL,  500
.equ SYS_I2S_TICKS,  501
.equ APPF_MODEL,     4
.equ GGUF_MAGIC,     0x46554747         # "GGUF"
