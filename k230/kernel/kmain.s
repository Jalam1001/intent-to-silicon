# kmain.s - Intent to Silicon v0.2, RISC-V K230: layer 2, the S-mode kernel.
#
# One application, one address space, no scheduler, no interrupts. The kernel
#   - turns on Sv39 paging with kernel-only mappings for itself and UART0,
#   - checks that PMP keeps the boot stage closed to S-mode,
#   - copies the embedded application into its own physical pages and maps
#     them for U-mode (code R-X, data RW-, stack RW- with a guard page),
#   - runs it in U-mode and serves three system calls: read, write, exit,
#   - checks every pointer an application passes in, and touches user memory
#     only with sstatus.SUM set for that one copy,
#   - on an application fault reports it, re-checks its own integrity and,
#     for applications that ask for it, starts them again.

.include "platform.inc"

.equ MAX_RESTARTS, 64

.section .text
.global kmain, handle_user_trap, system_halt

kmain:
    li      t0, 0x5AFEC0DE5AFEC0DE
    la      t1, kernel_canary
    sd      t0, 0(t1)
    la      a0, msg_banner
    call    k_puts
    call    kernel_hash
    la      t0, kernel_hash_boot
    sd      a0, 0(t0)

.ifdef I2S_LLM
    call    model_validate              # v0.7: MMU still off, physical addresses
.endif
    call    mmu_init
    la      a0, msg_mmu
    call    k_puts
    csrr    a0, satp
    call    k_puthex
    li      a0, '\n'
    call    k_putc

    # PMP probe: read the first word of the boot stage from S-mode. PMP must
    # turn this into a load access fault (scause 5), which kernel_trap records.
    la      t0, probe_active
    li      t1, 1
    sd      t1, 0(t0)
    li      t2, DDR_BASE
.option push
.option norvc
    ld      t3, 0(t2)
.option pop
    la      a0, msg_pmp
    call    k_puts
    la      t0, probe_active
    ld      t1, 0(t0)
    bnez    t1, 1f                      # no trap at all: read succeeded
    la      t0, probe_cause
    ld      t1, 0(t0)
    li      t2, 5
    bne     t1, t2, 1f
    la      a0, msg_ok
    call    k_puts
    j       2f
1:  sd      zero, 0(t0)
    la      a0, msg_pmp_fail
    call    k_puts
2:
    call    app_validate
.ifdef I2S_LLM
    call    model_setup                 # v0.7: map model + arena for an APPF_MODEL app
.endif
    li      a0, 0
    call    load_app
    mv      s0, a0
    la      a0, msg_layout
    call    k_puts
    la      t0, app_rx_size
    ld      a0, 0(t0)
    call    k_putdec
    la      a0, msg_layout2
    call    k_puts
    la      t0, app_rw_memsz
    ld      a0, 0(t0)
    call    k_putdec
    la      a0, msg_layout3
    call    k_puts
    call    timer_init                  # v0.4
    la      a0, msg_timer
    call    k_puts

    rdtime  a0                          # boot stage entry -> here, 10 MHz time CSR
    la      t0, boot_t0
    ld      t0, 0(t0)
    sub     a0, a0, t0
    li      t0, 10
    divu    a0, a0, t0
    la      t0, boot_us
    sd      a0, 0(t0)
    la      a0, msg_boottime
    call    k_puts
    la      t0, boot_us
    ld      a0, 0(t0)
    call    k_putdec
    la      a0, msg_boottime2
    call    k_puts
    li      a0, 0
    call    say_starting
    mv      a0, s0
    j       user_return

# say_starting(a0 = run number)
say_starting:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    mv      s0, a0
    la      a0, msg_start
    call    k_puts
    call    put_app_name
    beqz    s0, 1f
    la      a0, msg_again
    call    k_puts
    mv      a0, s0
    call    k_putdec
1:  la      a0, msg_start2
    call    k_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

put_app_name:                           # 'name' from the header (max 16 bytes)
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    li      a0, '\''
    call    k_putc
    la      s0, app_blob
    addi    s0, s0, APPH_NAME
    li      s1, 16
1:  lbu     a0, 0(s0)
    beqz    a0, 2f
    call    k_putc
    addi    s0, s0, 1
    addi    s1, s1, -1
    bnez    s1, 1b
2:  li      a0, '\''
    call    k_putc
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# kernel_hash() -> a0: FNV-1a over 64-bit words of the kernel image
# (code, read-only data and the application blob).
kernel_hash:
    li      t0, KERNEL_BASE
    la      t1, __image_end
    li      a0, 0xcbf29ce484222325
    li      t2, 0x100000001b3
1:  bgeu    t0, t1, 2f
    ld      t3, 0(t0)
    xor     a0, a0, t3
    mul     a0, a0, t2
    addi    t0, t0, 8
    j       1b
2:  ret

# integrity_check(): kernel image hash and .bss canary must be as at boot.
integrity_check:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    call    kernel_hash
    la      t0, kernel_hash_boot
    ld      t0, 0(t0)
    bne     a0, t0, 1f
    la      t0, kernel_canary
    ld      t0, 0(t0)
    li      t1, 0x5AFEC0DE5AFEC0DE
    bne     t0, t1, 1f
    la      a0, msg_intact
    call    k_puts
    ld      ra, 0(sp)
    addi    sp, sp, 16
    ret
1:  la      a0, msg_corrupt
    call    k_puts
    j       system_halt

# app_validate(): check the embedded application header; record its sizes.
app_validate:
    la      t0, app_blob
    ld      t1, APPH_MAGIC(t0)
    li      t2, 0x3130505041533249      # "I2SAPP01"
    bne     t1, t2, bad_app
    ld      t1, APPH_RX_SIZE(t0)        # rx_size >= header, < 1 MiB
    li      t2, 64
    bltu    t1, t2, bad_app
    li      t2, 0x100000
    bgeu    t1, t2, bad_app
    la      t3, app_rx_size
    sd      t1, 0(t3)
    ld      t2, APPH_ENTRY(t0)          # USER_BASE + 64 <= entry < USER_BASE + rx_size
    li      t3, USER_BASE + 64
    bltu    t2, t3, bad_app
    li      t3, USER_BASE
    add     t3, t3, t1
    bgeu    t2, t3, bad_app
    ld      t4, APPH_RW_FILESZ(t0)
    ld      t5, APPH_RW_MEMSZ(t0)
    bltu    t5, t4, bad_app
    li      t2, 0x100000
    bgeu    t5, t2, bad_app
    la      t3, app_rw_filesz
    sd      t4, 0(t3)
    la      t3, app_rw_memsz
    sd      t5, 0(t3)
    li      t2, 4095                    # page counts
    add     t3, t1, t2
    srli    t3, t3, 12
    add     t4, t5, t2
    srli    t4, t4, 12
    la      t6, app_rx_pages
    sd      t3, 0(t6)
    la      t6, app_rw_pages
    sd      t4, 0(t6)
    add     t6, t3, t4
    li      t2, USER_MAX_PAGES
    bgtu    t6, t2, bad_app
    slli    t3, t3, 12                  # data starts on the page after the code
    li      t2, USER_BASE
    add     t3, t3, t2
    la      t6, app_rw_va
    sd      t3, 0(t6)
    ld      t1, APPH_FLAGS(t0)
    la      t6, app_flags
    sd      t1, 0(t6)
    ret
bad_app:
    la      a0, msg_badapp
    call    k_puts
    j       system_halt

# zero(a0 = start, a1 = end), 8-byte aligned
zero_range:
1:  bgeu    a0, a1, 2f
    sd      zero, 0(a0)
    addi    a0, a0, 8
    j       1b
2:  ret

# copy(a0 = dst, a1 = src, a2 = length in bytes)
copy_bytes:
1:  beqz    a2, 2f
    lbu     t0, 0(a1)
    sb      t0, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    a2, a2, -1
    j       1b
2:  ret

# load_app(a0 = run number) -> a0 = trap frame set up to enter the app
load_app:
    addi    sp, sp, -48
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    sd      s2, 24(sp)
    sd      s3, 32(sp)
    mv      s3, a0
    call    unmap_user_pages
    # clear the pages the app will get: code + data, and the stack
    la      t0, app_rx_pages
    ld      s0, 0(t0)                   # s0 = rx pages
    la      t0, app_rw_pages
    ld      s1, 0(t0)                   # s1 = rw pages
    add     t1, s0, s1
    slli    t1, t1, 12
    li      a0, USER_PHYS_BASE
    add     a1, a0, t1
    call    zero_range
    li      a0, USER_PHYS_END - USER_STACK_PAGES * 4096
    li      a1, USER_PHYS_END
    call    zero_range
    # copy code+read-only data, then initialised data, from the blob
    li      a0, USER_PHYS_BASE
    la      a1, app_blob
    la      t0, app_rx_size
    ld      a2, 0(t0)
    call    copy_bytes
    slli    a0, s0, 12
    li      t0, USER_PHYS_BASE
    add     a0, a0, t0
    la      a1, app_blob
    la      t0, app_rx_size
    ld      t0, 0(t0)
    add     a1, a1, t0
    la      t0, app_rw_filesz
    ld      a2, 0(t0)
    call    copy_bytes
    # map code pages R-X
    li      s2, 0
1:  bgeu    s2, s0, 2f
    slli    t0, s2, 12
    li      a0, USER_BASE
    add     a0, a0, t0
    li      a1, USER_PHYS_BASE
    add     a1, a1, t0
.ifdef MUT_CODE_WRITABLE
    li      a2, PTE_R | PTE_X | PTE_W
.else
    li      a2, PTE_R | PTE_X
.endif
    call    map_user_page
    addi    s2, s2, 1
    j       1b
    # map data pages RW-
2:  li      s2, 0
3:  bgeu    s2, s1, 4f
    add     t0, s0, s2
    slli    t0, t0, 12
    li      a0, USER_BASE
    add     a0, a0, t0
    li      a1, USER_PHYS_BASE
    add     a1, a1, t0
.ifdef MUT_DATA_EXEC
    li      a2, PTE_R | PTE_W | PTE_X
.else
    li      a2, PTE_R | PTE_W
.endif
    call    map_user_page
    addi    s2, s2, 1
    j       3b
    # map stack pages RW-; the page below them stays unmapped (guard)
4:  li      s2, 1
5:  li      t0, USER_STACK_PAGES
    bgtu    s2, t0, 6f
    slli    t0, s2, 12
    li      a0, USER_STACK_TOP
    sub     a0, a0, t0
    li      a1, USER_PHYS_END
    sub     a1, a1, t0
.ifdef MUT_DATA_EXEC
    li      a2, PTE_R | PTE_W | PTE_X
.else
    li      a2, PTE_R | PTE_W
.endif
    call    map_user_page
    addi    s2, s2, 1
    j       5b
6:
.ifdef I2S_LLM
    la      t0, model_mapped            # v0.7: a fresh, zeroed arena for every run
    ld      t0, 0(t0)
    beqz    t0, 7f
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    li      a0, ARENA_VA
    li      a1, ARENA_VA + ARENA_SIZE
    call    zero_range
    li      t0, SSTATUS_SUM
    csrc    sstatus, t0
7:
.endif
    fence.i
    sfence.vma
    # trap frame: everything zero except pc, sp and a0 = run number
    la      a0, trap_frame
    addi    a1, a0, 272
    call    zero_range
    la      a0, trap_frame
    la      t0, app_blob
    ld      t0, APPH_ENTRY(t0)
    sd      t0, 256(a0)
    li      t0, USER_STACK_TOP
    sd      t0, 16(a0)
    sd      s3, 80(a0)
    # return to U-mode with interrupts off, no SUM, FPU usable and clean
    li      t0, SSTATUS_SPP | SSTATUS_SPIE | SSTATUS_SUM | SSTATUS_FS_MASK
    csrc    sstatus, t0
    li      t0, SSTATUS_FS_INITIAL
    csrs    sstatus, t0
    csrw    fcsr, zero
.ifdef MUT_COUNTERS
    li      t0, 7
    csrw    scounteren, t0
.else
    csrw    scounteren, zero            # no cycle/time/instret for U-mode
.endif
    la      t0, run_number
    sd      s3, 0(t0)
    call    timer_start                 # v0.4: full time budget for this run
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    ld      s2, 24(sp)
    ld      s3, 32(sp)
    addi    sp, sp, 48
    ret

# handle_user_trap(a0 = trap frame) -> a0 = trap frame to resume
handle_user_trap:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    csrr    t0, scause
    bltz    t0, timer_trap              # an interrupt (scause bit 63)
    li      t1, 8                       # environment call from U-mode
    bne     t0, t1, user_fault
    ld      t0, 256(s0)
    addi    t0, t0, 4
    sd      t0, 256(s0)
    ld      t0, 136(s0)                 # a7 = system call number
    ld      a0, 80(s0)
    ld      a1, 88(s0)
    ld      a2, 96(s0)
    li      t1, SYS_WRITE
    beq     t0, t1, sys_write
    li      t1, SYS_READ
    beq     t0, t1, sys_read
    li      t1, SYS_EXIT
    beq     t0, t1, sys_exit
.ifdef I2S_LLM
    li      t1, SYS_I2S_MODEL
    beq     t0, t1, sys_model
    li      t1, SYS_I2S_TICKS
    beq     t0, t1, sys_ticks
.endif
    li      a0, -ENOSYS
syscall_ret:
    sd      a0, 80(s0)
    call    timer_start                 # v0.4: the app asked the kernel: new time budget
trap_resume:
    mv      a0, s0
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# write(fd = 1 or 2, buf, len) -> len or -errno
sys_write:
    addi    t1, a0, -1
    li      t2, 1
    bgtu    t1, t2, 9f                  # fd not 1 or 2
    mv      s1, a2
    mv      a0, a1
    mv      a1, a2
    li      a2, 0
    mv      t6, a0
    call    user_range_check
    bnez    a0, syscall_ret
    ld      t3, 88(s0)                  # buf
    add     t4, t3, s1                  # end
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    li      t0, UART0_BASE
1:  bgeu    t3, t4, 3f
    lbu     t1, 0(t3)
2:  lw      t2, UART_LSR(t0)
    andi    t2, t2, LSR_THRE
    beqz    t2, 2b
    sw      t1, UART_THR(t0)
    addi    t3, t3, 1
    j       1b
3:  li      t0, SSTATUS_SUM
    csrc    sstatus, t0
    mv      a0, s1
    j       syscall_ret
9:  li      a0, -EBADF
    j       syscall_ret

# read(fd = 0, buf, len) -> 1 byte read (waits), 0 if len = 0, or -errno
sys_read:
    bnez    a0, 9f
    beqz    a2, 8f
    mv      a0, a1
    li      a1, 1
    li      a2, 1
    call    user_range_check
    bnez    a0, syscall_ret
    call    k_getc
    ld      t3, 88(s0)
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    sb      a0, 0(t3)
    csrc    sstatus, t0
    li      a0, 1
    j       syscall_ret
8:  li      a0, 0
    j       syscall_ret
9:  li      a0, -EBADF
    j       syscall_ret

.ifdef I2S_LLM
# v0.7, only for an app that declared APPF_MODEL (else -ENOSYS):
# model() -> a0 = model file address (0 if none), a1 = its size,
#            a2 = arena address, a3 = arena size
sys_model:
    la      t0, app_flags
    ld      t0, 0(t0)
    andi    t0, t0, APPF_MODEL
    beqz    t0, 9f
    li      a0, 0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    la      t0, model_mapped
    ld      t0, 0(t0)
    beqz    t0, 1f
    la      t0, model_size              # the size also when the file was refused,
    ld      a1, 0(t0)                   # so the app can say why
    la      t0, model_ok
    ld      t0, 0(t0)
    beqz    t0, 2f
    li      a0, MODEL_FILE_VA
2:  li      a2, ARENA_VA
    li      a3, ARENA_SIZE
1:  sd      a1, 88(s0)
    sd      a2, 96(s0)
    sd      a3, 104(s0)
    j       syscall_ret
9:  li      a0, -ENOSYS
    j       syscall_ret
# ticks() -> a0 = time CSR (10 MHz), a1 = its frequency
sys_ticks:
    la      t0, app_flags
    ld      t0, 0(t0)
    andi    t0, t0, APPF_MODEL
    beqz    t0, 9b
    rdtime  a0
    li      a1, TIME_HZ
    sd      a1, 88(s0)
    j       syscall_ret

# model_validate(): MMU off. The model region holds the file size (64-bit) and,
# one page later, the file. Accept a GGUF file of version 2 or 3 whose size
# fits the region; the app checks the rest of the file itself.
model_validate:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    la      t0, model_ok
    sd      zero, 0(t0)
    li      t0, MODEL_INFO_PA
    ld      t1, 0(t0)
    la      t2, model_size
    sd      t1, 0(t2)
    li      t3, 24
    bltu    t1, t3, 8f                  # no size or too small: no model loaded
    li      t3, MODEL_MAX
    bgtu    t1, t3, 7f
    li      t0, MODEL_FILE_PA
    lwu     t1, 0(t0)
    li      t2, GGUF_MAGIC
    bne     t1, t2, 6f
    lwu     t1, 4(t0)
    addi    t1, t1, -2
    li      t2, 1
    bgtu    t1, t2, 6f
    la      t0, model_ok
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, msg_model
    call    k_puts
    li      t0, MODEL_FILE_PA
    lwu     a0, 4(t0)
    call    k_putdec
    la      a0, msg_model2
    call    k_puts
    la      t0, model_size
    ld      a0, 0(t0)
    call    k_putdec
    la      a0, msg_model3
    call    k_puts
    j       9f
6:  la      a0, msg_nogguf
    j       5f
7:  la      a0, msg_toobig
    j       5f
8:  la      a0, msg_nomodel
5:  call    k_puts
9:  ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# model_setup(): map the model and the arena for an app that declared APPF_MODEL
model_setup:
    la      t0, app_flags
    ld      t0, 0(t0)
    andi    t0, t0, APPF_MODEL
    beqz    t0, 1f
    addi    sp, sp, -16
    sd      ra, 0(sp)
    call    model_map
    la      t0, model_mapped
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, msg_arena
    call    k_puts
    ld      ra, 0(sp)
    addi    sp, sp, 16
1:  ret
.endif

# exit(status): report, check integrity, halt the system
sys_exit:
    mv      s1, a0
    la      a0, msg_exit
    call    k_puts
    call    put_app_name
    la      a0, msg_exit2
    call    k_puts
    mv      a0, s1
    bgez    a0, 1f
    neg     s1, a0
    li      a0, '-'
    call    k_putc
    mv      a0, s1
1:  call    k_putdec
    li      a0, '\n'
    call    k_putc
    call    integrity_check
    j       system_halt

# user_range_check(a0 = addr, a1 = len, a2 = needs write) -> a0 = 0 or -EFAULT
# The whole range must lie in one region the application owns:
# code (read-only), data (read-write) or stack (read-write).
user_range_check:
.ifdef MUT_NO_PTR_CHECK
    li      a0, 0
    ret
.endif
    beqz    a1, 8f
    li      t0, IO_MAX
    bgtu    a1, t0, 9f
    add     t1, a0, a1                  # end (exclusive)
    bltu    t1, a0, 9f                  # wrapped around
    # code: [USER_BASE, USER_BASE + rx_pages*4K), read only
    bnez    a2, 1f
    li      t2, USER_BASE
    la      t3, app_rx_pages
    ld      t3, 0(t3)
    slli    t3, t3, 12
    add     t3, t3, t2
    bltu    a0, t2, 1f
    bleu    t1, t3, 8f
    # data: [rw_va, rw_va + rw_pages*4K)
1:  la      t2, app_rw_va
    ld      t2, 0(t2)
    la      t3, app_rw_pages
    ld      t3, 0(t3)
    slli    t3, t3, 12
    add     t3, t3, t2
    bltu    a0, t2, 2f
    bleu    t1, t3, 8f
    # stack: [USER_STACK_TOP - pages*4K, USER_STACK_TOP)
2:  li      t2, USER_STACK_TOP - USER_STACK_PAGES * 4096
    li      t3, USER_STACK_TOP
    bltu    a0, t2, 9f
    bleu    t1, t3, 8f
9:  li      a0, -EFAULT
    ret
8:  li      a0, 0
    ret

# v0.4: an interrupt from U-mode. The timer tick resumes the application,
# unless it has run RUN_LIMIT_S seconds without a system call; any other
# interrupt is unexpected and handled like a fault.
timer_trap:
    li      t1, IRQ_S_TIMER
    bne     t0, t1, user_fault
    call    timer_tick
    beqz    a0, trap_resume
    la      a0, msg_tstop
    call    k_puts
    call    put_app_name
    la      a0, msg_tstop2
    call    k_puts
    li      a0, RUN_LIMIT_S
    call    k_putdec
    la      a0, msg_tstop3
    call    k_puts
    ld      a0, 256(s0)
    call    k_puthex
    li      a0, '\n'
    call    k_putc
    j       fault_end

# An exception from U-mode other than a system call.
user_fault:
    mv      s1, t0                      # scause
    la      a0, msg_fault
    call    k_puts
    li      t0, 16
    bgeu    s1, t0, 1f
    la      t0, cause_names
    slli    t1, s1, 3
    add     t0, t0, t1
    ld      a0, 0(t0)
    call    k_puts
1:  la      a0, msg_fault2
    call    k_puts
    mv      a0, s1
    call    k_puthex
    la      a0, msg_fault3
    call    k_puts
    ld      a0, 256(s0)
    call    k_puthex
    la      a0, msg_fault4
    call    k_puts
    csrr    a0, stval
    call    k_puthex
    li      a0, '\n'
    call    k_putc
fault_end:
    call    integrity_check
    la      t0, app_flags
    ld      t0, 0(t0)
    andi    t0, t0, APPF_RESTART
    beqz    t0, 2f
    la      t0, run_number
    ld      a0, 0(t0)
    addi    a0, a0, 1
    li      t1, MAX_RESTARTS
    bgtu    a0, t1, 3f
    mv      s1, a0
    call    load_app
    mv      a0, s1
    call    say_starting
    la      a0, trap_frame
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret
3:  la      a0, msg_toomany
    call    k_puts
2:  la      a0, msg_stopped
    call    k_puts
    # fall through

# system_halt(): ask the boot stage (M-mode) for a system reset, SBI SRST.
system_halt:
    la      a0, msg_halt
    call    k_puts
    li      a7, SBI_EXT_SRST
    li      a6, 0                       # function: system_reset
    li      a0, 0                       # type: shutdown
    li      a1, 0                       # reason: none
    ecall
1:  wfi
    j       1b

.section .rodata
msg_banner:   .ascii "[kernel] Intent to Silicon v"
.include "version.inc"
              .asciz ", S-mode kernel on RISC-V K230 (C908 core)\n"
msg_mmu:      .asciz "[kernel] Sv39 paging on, satp "
msg_pmp:      .asciz "[kernel] PMP: boot stage unreadable from S-mode: "
msg_ok:       .asciz "OK\n"
msg_pmp_fail: .asciz "FAILED\n"
msg_layout:   .asciz "[kernel] app in U-mode: code "
msg_layout2:  .asciz " B R-X, data "
msg_layout3:  .asciz " B RW-, stack 16 KiB RW-, guard page\n"
msg_boottime: .asciz "[kernel] boot took "
msg_boottime2: .asciz " us from boot stage entry to U-mode start (time CSR)\n"
msg_start:    .asciz "[kernel] starting "
msg_again:    .asciz " again, run "
msg_start2:   .asciz " in U-mode\n"
msg_exit:     .asciz "\n[kernel] "
msg_exit2:    .asciz " exited with status "
msg_fault:    .asciz "\n[kernel] application fault: "
msg_fault2:   .asciz " (scause "
msg_fault3:   .asciz ") at pc "
msg_fault4:   .asciz " address "
msg_intact:   .asciz "[kernel] integrity check: kernel unchanged\n"
msg_corrupt:  .asciz "[kernel] INTEGRITY CHECK FAILED: kernel memory changed\n"
msg_badapp:   .asciz "[kernel] application header invalid\n"
msg_toomany:  .asciz "[kernel] too many restarts\n"
msg_stopped:  .asciz "[kernel] application stopped\n"
msg_halt:     .asciz "[kernel] system halt\n"
.ifdef I2S_LLM
msg_model:    .asciz "[kernel] model file: GGUF version "
msg_model2:   .asciz ", "
msg_model3:   .asciz " bytes at 0x40001000, read-only for the app\n"
msg_nogguf:   .asciz "[kernel] model file: not a GGUF file (version 2 or 3); the app gets no model\n"
msg_toobig:   .asciz "[kernel] model file: larger than the 1 GiB model region; the app gets no model\n"
msg_nomodel:  .asciz "[kernel] model file: none loaded; the app gets no model\n"
msg_arena:    .asciz "[kernel] model mapped R-- at 0xC0001000, working memory 268,435,456 B RW- at 0x100000000 (zeroed every run), neither executable\n"
.endif
msg_timer:    .ascii "[kernel] timer: supervisor timer (Sstc), 100 ticks per second from the 10 MHz time counter; "
              .asciz "an application that runs 5 s in U-mode without a system call is stopped\n"
msg_tstop:    .asciz "\n[kernel] timer: "
msg_tstop2:   .asciz " ran "
msg_tstop3:   .asciz " s in U-mode without a system call, stopped at pc "

c0:  .asciz "instruction address misaligned"
c1:  .asciz "instruction access fault"
c2:  .asciz "illegal instruction"
c3:  .asciz "breakpoint"
c4:  .asciz "load address misaligned"
c5:  .asciz "load access fault"
c6:  .asciz "store address misaligned"
c7:  .asciz "store access fault"
c8:  .asciz "ecall"
c9:  .asciz "ecall from S-mode"
c10: .asciz "reserved"
c12: .asciz "instruction page fault"
c13: .asciz "load page fault"
c15: .asciz "store page fault"
.balign 8
cause_names:
    .dword c0, c1, c2, c3, c4, c5, c6, c7, c8, c9, c10, c10, c12, c13, c10, c15

.section .rodata.appblob, "a"
.balign 8
.global app_blob
app_blob:
.incbin "app.bin"
.balign 8

.section .bss.canary, "aw", @nobits
.global kernel_canary
kernel_canary:  .space 8

.section .bss
.balign 8
.global probe_active, probe_cause
probe_active:     .space 8
probe_cause:      .space 8
.global boot_t0
boot_t0:          .space 8
kernel_hash_boot: .space 8
boot_us:          .space 8
app_rx_size:      .space 8
app_rw_filesz:    .space 8
app_rw_memsz:     .space 8
app_rx_pages:     .space 8
app_rw_pages:     .space 8
app_rw_va:        .space 8
app_flags:        .space 8
.ifdef I2S_LLM
model_ok:         .space 8
model_size:       .space 8
model_mapped:     .space 8
.endif
run_number:       .space 8
