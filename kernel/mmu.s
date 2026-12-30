// mmu.s - translation tables and MMU enable.
// Justification: hardware-enforced memory protection between the kernel
// (EL1) and the application (EL0), W^X, and kernel-only peripherals.
//
// 4 KiB granule, 32-bit VA (T0SZ = 32, walk starts at level 1),
// identity mapping. Tables: L1, L2 (0-1 GiB), L3 for the kernel 2 MiB,
// L3 for the user 2 MiB. Anything not described here is unmapped.

.include "platform.inc"

// descriptor bits
.equ D_TABLE,   3
.equ D_BLOCK,   1
.equ D_PAGE,    3
.equ D_NORMAL,  (0 << 2)        // MAIR index 0
.equ D_DEVICE,  (1 << 2)        // MAIR index 1
.equ D_AP_KRW,  (0 << 6)        // EL1 RW, EL0 none
.equ D_AP_URW,  (1 << 6)        // EL1 RW, EL0 RW
.equ D_AP_KRO,  (2 << 6)        // EL1 RO, EL0 none
.equ D_AP_URO,  (3 << 6)        // EL1 RO, EL0 RO
.equ D_ISH,     (3 << 8)
.equ D_AF,      (1 << 10)
.equ D_PXN,     (1 << 53)
.equ D_UXN,     (1 << 54)

.equ K_TEXT,  D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRO | D_UXN
.equ K_RO,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRO | D_UXN | D_PXN
.equ K_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRW | D_UXN | D_PXN
.equ U_RX,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URO | D_PXN
.equ U_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URW | D_UXN | D_PXN
.equ ALIAS,   D_BLOCK | D_NORMAL | D_ISH | D_AF | D_AP_KRW | D_UXN | D_PXN
.equ DEVICE,  D_BLOCK | D_DEVICE | D_AF | D_AP_KRW | D_UXN | D_PXN
.ifdef I2S_LLM
.equ UB_RO,   D_BLOCK | D_NORMAL | D_ISH | D_AF | D_AP_URO | D_UXN | D_PXN
.equ UB_RW,   D_BLOCK | D_NORMAL | D_ISH | D_AF | D_AP_URW | D_UXN | D_PXN
.endif

.section .text

// fill_l3(x0 = table, x1 = va start, x2 = va end, x3 = attributes)
fill_l3:
1:  cmp     x1, x2
    b.hs    2f
    ubfx    x4, x1, #12, #9
    orr     x5, x1, x3
    str     x5, [x0, x4, lsl #3]
    add     x1, x1, #0x1000
    b       1b
2:  ret

// mmu_build_tables: called with the MMU off, after app_validate.
.global mmu_build_tables
mmu_build_tables:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    ldr     x19, =__pt_start            // L1
    add     x20, x19, #0x1000           // L2

    orr     x0, x20, #D_TABLE
    str     x0, [x19]                   // L1[0] -> L2 (0-1 GiB)

    add     x0, x19, #0x2000            // L3 kernel
    orr     x0, x0, #D_TABLE
    str     x0, [x20, #0]               // L2[0]: 0x000000-0x1FFFFF
    add     x0, x19, #0x3000            // L3 user
    orr     x0, x0, #D_TABLE
    str     x0, [x20, #8]               // L2[1]: 0x200000-0x3FFFFF
    ldr     x0, =(USER_BASE | ALIAS)
    str     x0, [x20, #16]              // L2[2]: kernel alias of user region

    // peripherals 0x3F000000-0x3FFFFFFF: L2[504..511], device, kernel only
    ldr     x1, =PERIPH_BASE
    ldr     x2, =PERIPH_END
    ldr     x3, =DEVICE
1:  cmp     x1, x2
    b.hs    2f
    lsr     x4, x1, #21
    orr     x5, x1, x3
    str     x5, [x20, x4, lsl #3]
    add     x1, x1, #0x200000
    b       1b
2:
    // kernel L3
    add     x0, x19, #0x2000
    ldr     x1, =__kernel_start
    ldr     x2, =__text_end
    ldr     x3, =K_TEXT
    bl      fill_l3
    add     x0, x19, #0x2000
    ldr     x1, =__text_end
    ldr     x2, =__rodata_end
    ldr     x3, =K_RO
    bl      fill_l3
    add     x0, x19, #0x2000
    ldr     x1, =__bss_start
    ldr     x2, =__bss_end
    ldr     x3, =K_RW
    bl      fill_l3
    add     x0, x19, #0x2000
    ldr     x1, =__kstack_bottom
    ldr     x2, =__kstack_top
    ldr     x3, =K_RW
    bl      fill_l3
    add     x0, x19, #0x2000
    ldr     x1, =__pt_start
    ldr     x2, =__pt_end
    ldr     x3, =K_RO                   // tables are read-only once live
    bl      fill_l3

    // user L3, from the validated application header
    ldr     x4, =app_rx_size
    ldr     x4, [x4]
    ldr     x5, =app_rw_memsz
    ldr     x5, [x5]
    add     x0, x19, #0x3000
    ldr     x1, =USER_BASE
    add     x2, x1, x4
    ldr     x3, =U_RX
    bl      fill_l3
    ldr     x4, =app_rx_size
    ldr     x4, [x4]
    ldr     x5, =app_rw_memsz
    ldr     x5, [x5]
    add     x0, x19, #0x3000
    ldr     x1, =USER_BASE
    add     x1, x1, x4
    add     x2, x1, x5
    ldr     x3, =U_RW
    bl      fill_l3
    add     x0, x19, #0x3000
    ldr     x1, =USER_STACK_BASE
    ldr     x2, =USER_STACK_TOP
    ldr     x3, =U_RW
    bl      fill_l3

.ifdef I2S_LLM
    // model file (read-only, 2 MiB blocks covering model_size) and arena
    // (read-write), both never executable, only when the model checked out
    ldr     x0, =model_ok
    ldr     x0, [x0]
    cbz     x0, 6f
    ldr     x1, =MODEL_BASE
    ldr     x2, =model_size
    ldr     x2, [x2]
    add     x2, x1, x2
    ldr     x3, =UB_RO
4:  lsr     x4, x1, #21
    orr     x5, x1, x3
    str     x5, [x20, x4, lsl #3]
    add     x1, x1, #0x200000
    cmp     x1, x2
    b.lo    4b
    ldr     x1, =ARENA_BASE
    ldr     x2, =(ARENA_BASE + ARENA_SIZE)
    ldr     x3, =UB_RW
5:  lsr     x4, x1, #21
    orr     x5, x1, x3
    str     x5, [x20, x4, lsl #3]
    add     x1, x1, #0x200000
    cmp     x1, x2
    b.lo    5b
6:
.endif
    // tables were written with the MMU and caches off: clean+invalidate
    ldr     x0, =__pt_start
    ldr     x1, =__pt_end
3:  dc      civac, x0
    add     x0, x0, #64
    cmp     x0, x1
    b.lo    3b
    dsb     sy

    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// mmu_enable
.global mmu_enable
mmu_enable:
    ldr     x0, =0xFF                   // attr0 normal WB, attr1 device nGnRnE
    msr     mair_el1, x0
    // TCR_EL1: T0SZ=32, IRGN0=WBWA, ORGN0=WBWA, SH0=inner, TG0=4K,
    //          T1SZ=32, EPD1=1 (no TTBR1 walks), IPS=32-bit
    ldr     x0, =((32 << 0) | (1 << 8) | (1 << 10) | (3 << 12) | (32 << 16) | (1 << 23))
    msr     tcr_el1, x0
    ldr     x0, =__pt_start
    msr     ttbr0_el1, x0
    isb
    tlbi    vmalle1
    dsb     ish
    isb
    // SCTLR_EL1 = RES1 | M | C | SA | SA0 | I | WXN
    // nTWI = nTWE = 0 (trap WFI/WFE at EL0), UMA = 0 (trap DAIF at EL0),
    // UCT = UCI = DZE = 0 (trap cache/CTR/DC ZVA at EL0)
    ldr     x0, =(0x30D00800 | (1 << 0) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 12) | (1 << 19))
    msr     sctlr_el1, x0
    isb
    ret
