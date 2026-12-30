# mmu.s - Sv39 page tables (4 KiB pages only).
#
# Virtual address space (one address space; kernel pages lack the U bit):
#   0x00000000-0x00000FFF  boot stage page, R-- kernel only; PMP keeps it closed
#                          to S- and U-mode whatever the PTE says
#   0x00001000-...         kernel image R-X, kernel only (code, read-only data,
#                          app blob)
#   kernel .bss            RW-, kernel only (state, page tables, stack)
#   0x00100000-0x001FFFFF  application physical pages, RW-, kernel only
#                          (the loader writes through this mapping)
#   0x40000000-...         application: code R-X U, data RW- U
#   0x400FC000-0x400FFFFF  application stack RW- U, unmapped guard page below
#   0x91400000             UART0 RW-, kernel only
# Everything else is unmapped. A, D are preset (no hardware A/D update).

.include "platform.inc"

.section .text
.global mmu_init, map_user_page, unmap_user_pages

# pte_for(a0 = physical address, a1 = flags) -> a0 = leaf PTE
.macro LEAF reg_pa, reg_flags, reg_out
    srli    \reg_out, \reg_pa, 12
    slli    \reg_out, \reg_out, 10
    or      \reg_out, \reg_out, \reg_flags
.endm

# link(a0 = table entry address, a1 = next table physical address)
link_table:
    srli    t0, a1, 12
    slli    t0, t0, 10
    ori     t0, t0, PTE_V
    sd      t0, 0(a0)
    ret

# map_range(a0 = start, a1 = end, a2 = flags): identity map [start, end) in pt_l0_low
map_range:
    la      t2, pt_l0_low
    srli    t3, a0, 12
    slli    t3, t3, 12
1:  bgeu    t3, a1, 2f
    srli    t4, t3, 12
    andi    t4, t4, 0x1FF
    slli    t4, t4, 3
    add     t4, t4, t2
    LEAF    t3, a2, t5
    sd      t5, 0(t4)
    li      t6, 4096
    add     t3, t3, t6
    j       1b
2:  ret

# mmu_init(): build the kernel mappings and turn on Sv39.
mmu_init:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    # root[0] -> l1_low, l1_low[0] -> l0_low      (VA 0 .. 2 MiB)
    la      a0, pt_root
    la      a1, pt_l1_low
    call    link_table
    la      a0, pt_l1_low
    la      a1, pt_l0_low
    call    link_table
    # root[1] -> l1_user, l1_user[0] -> l0_user   (VA 0x40000000 .. +2 MiB)
    la      a0, pt_root
    addi    a0, a0, 1*8
    la      a1, pt_l1_user
    call    link_table
    la      a0, pt_l1_user
    la      a1, pt_l0_user
    call    link_table
    # root[2] -> l1_io, l1_io[(0x91400000>>21)&511] -> l0_io
    la      a0, pt_root
    addi    a0, a0, 2*8
    la      a1, pt_l1_io
    call    link_table
    la      a0, pt_l1_io
    li      t0, ((UART0_BASE >> 21) & 0x1FF) * 8
    add     a0, a0, t0
    la      a1, pt_l0_io
    call    link_table
    # UART0 page
    li      t0, UART0_BASE
    li      t1, PTE_V | PTE_R | PTE_W | PTE_A | PTE_D
    LEAF    t0, t1, t2
    la      t3, pt_l0_io
    li      t4, ((UART0_BASE >> 12) & 0x1FF) * 8
    add     t3, t3, t4
    sd      t2, 0(t3)
    # kernel image after the boot page: R-X (code, read-only data, app blob)
    li      a0, 4096
    la      a1, __image_end
    li      a2, PTE_V | PTE_R | PTE_X | PTE_A
    call    map_range
    # kernel .bss: RW-
    la      a0, __kbss_start
    la      a1, __kbss_end
    li      a2, PTE_V | PTE_R | PTE_W | PTE_A | PTE_D
    call    map_range
    # application physical pages: RW- (loader access only)
    li      a0, USER_PHYS_BASE
    li      a1, USER_PHYS_END
    li      a2, PTE_V | PTE_R | PTE_W | PTE_A | PTE_D
    call    map_range
    # Page 0 is the boot stage. Map it readable only so that the kernel's
    # PMP self-check reaches PMP: PMP keeps it closed to S-mode whatever
    # the page table says.
    la      t2, pt_l0_low
    li      t0, 0
    li      t1, PTE_V | PTE_R | PTE_A
    LEAF    t0, t1, t3
    sd      t3, 0(t2)
    # satp = Sv39 | root PPN
    la      t0, pt_root
    srli    t0, t0, 12
    li      t1, SATP_SV39
    slli    t1, t1, 60
    or      t0, t0, t1
    sfence.vma
    csrw    satp, t0
    sfence.vma
    ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# map_user_page(a0 = virtual address in the user window, a1 = physical, a2 = flags)
map_user_page:
    li      t0, USER_BASE
    sub     t0, a0, t0
    srli    t0, t0, 12
    andi    t0, t0, 0x1FF
    slli    t0, t0, 3
    la      t1, pt_l0_user
    add     t1, t1, t0
    ori     a2, a2, PTE_V | PTE_U | PTE_A
    andi    t2, a2, PTE_W
    beqz    t2, 1f
    ori     a2, a2, PTE_D
1:  LEAF    a1, a2, t2
    sd      t2, 0(t1)
    ret

# unmap_user_pages(): clear every user mapping and flush the TLB
unmap_user_pages:
    la      t0, pt_l0_user
    li      t1, 512
1:  sd      zero, 0(t0)
    addi    t0, t0, 8
    addi    t1, t1, -1
    bnez    t1, 1b
    sfence.vma
    ret

.ifdef I2S_LLM
.global model_map
# model_map(): v0.7, for an app with APPF_MODEL when the model file checked out:
# root[3] = 1 GiB leaf for the model region (R-- U), root[4] -> l1_arena with
# 2 MiB leaves for the arena (RW- U). No X anywhere.
model_map:
    li      t0, MODEL_INFO_PA
    li      t1, PTE_V | PTE_R | PTE_U | PTE_A
.ifdef MUT_MODEL_WRITABLE
    li      t1, PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D
.endif
    LEAF    t0, t1, t2
    la      t3, pt_root
    sd      t2, 3*8(t3)
    la      t4, pt_l1_arena
    srli    t5, t4, 12
    slli    t5, t5, 10
    ori     t5, t5, PTE_V
    sd      t5, 4*8(t3)
    li      t0, ARENA_PA
    li      t6, ARENA_PA + ARENA_SIZE
.ifdef MUT_ARENA_EXEC
    li      t1, PTE_V | PTE_R | PTE_W | PTE_X | PTE_U | PTE_A | PTE_D
.else
    li      t1, PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D
.endif
1:  bgeu    t0, t6, 2f
    LEAF    t0, t1, t2
    sd      t2, 0(t4)
    addi    t4, t4, 8
    li      t5, 0x200000
    add     t0, t0, t5
    j       1b
2:  sfence.vma
    ret
.endif

.section .bss
.balign 4096
.global pt_root
pt_root:    .space 4096
pt_l1_low:  .space 4096
pt_l0_low:  .space 4096
pt_l1_user: .space 4096
pt_l0_user: .space 4096
pt_l1_io:   .space 4096
pt_l0_io:   .space 4096
.ifdef I2S_LLM
pt_l1_arena: .space 4096
.endif
