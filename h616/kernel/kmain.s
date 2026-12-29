// kmain.s - Layer 3 kernel core: initialization, application loading,
// running at EL0, termination, integrity checking and system halt.

.include "platform.inc"

.section .text

// kernel_main(x0 = exception level at boot). Entered at EL1, MMU off.
.global kernel_main
kernel_main:
    ldr     x1, =boot_el
    str     x0, [x1]
    adr     x0, vectors                 // exception vector table
    msr     vbar_el1, x0
    mov     x0, #(3 << 20)              // CPACR_EL1.FPEN: FP/SIMD allowed (calculator)
    msr     cpacr_el1, x0
    msr     cntkctl_el1, xzr            // no EL0 access to timers/counters
    msr     mdscr_el1, xzr
    isb

    ldr     x0, =msg_kinit
    bl      kputs
    adr     x0, vectors
    bl      kput_hex
    ldr     x0, =msg_kinit2
    bl      kputs

    bl      app_validate
    bl      mmu_build_tables
    bl      mmu_enable

    mrs     x0, sctlr_el1
    tbnz    x0, #0, 1f
    ldr     x0, =msg_mmu_fail
    bl      kputs
    b       system_halt
1:  ldr     x0, =msg_mmu
    bl      kputs
    mrs     x0, sctlr_el1
    bl      kput_hex
    ldr     x0, =msg_mmu2
    bl      kputs

    bl      timer_init
    ldr     x0, =msg_timer
    bl      kputs
    bl      integrity_baseline

    ldr     x0, =run_count
    str     xzr, [x0]
run_loop:
    bl      app_load
    ldr     x0, =run_count
    ldr     x19, [x0]
    cbnz    x19, 2f
    ldr     x0, =msg_ustart
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_ustart2
    bl      kputs
    ldr     x0, =app_entry
    ldr     x0, [x0]
    bl      kput_hex
    ldr     x0, =msg_ustart3
    bl      kputs
    b       3f
2:  ldr     x0, =msg_restart
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_restart2
    bl      kputs
    mov     x0, x19
    bl      kput_dec
    ldr     x0, =msg_restart3
    bl      kputs
3:  bl      uart_flush
    mov     x0, x19
    b       enter_user

// enter_user(x0 = argument for the application). Does not return.
enter_user:
    ldr     x1, =__kstack_top           // fresh kernel stack per entry
    mov     sp, x1
    mov     x19, x0
    bl      timer_start                 // full time budget, first tick in 10 ms
    mov     x0, x19
    ldr     x1, =USER_STACK_TOP
    msr     sp_el0, x1
    ldr     x1, =app_entry
    ldr     x1, [x1]
    msr     elr_el1, x1
    msr     spsr_el1, xzr               // EL0t, AArch64
    msr     fpcr, xzr                   // FP state starts clean on every run
    msr     fpsr, xzr
    movi    v0.16b, #0
    movi    v1.16b, #0
    movi    v2.16b, #0
    movi    v3.16b, #0
    movi    v4.16b, #0
    movi    v5.16b, #0
    movi    v6.16b, #0
    movi    v7.16b, #0
    movi    v8.16b, #0
    movi    v9.16b, #0
    movi    v10.16b, #0
    movi    v11.16b, #0
    movi    v12.16b, #0
    movi    v13.16b, #0
    movi    v14.16b, #0
    movi    v15.16b, #0
    movi    v16.16b, #0
    movi    v17.16b, #0
    movi    v18.16b, #0
    movi    v19.16b, #0
    movi    v20.16b, #0
    movi    v21.16b, #0
    movi    v22.16b, #0
    movi    v23.16b, #0
    movi    v24.16b, #0
    movi    v25.16b, #0
    movi    v26.16b, #0
    movi    v27.16b, #0
    movi    v28.16b, #0
    movi    v29.16b, #0
    movi    v30.16b, #0
    movi    v31.16b, #0
    mov     x1, #0
    mov     x2, #0
    mov     x3, #0
    mov     x4, #0
    mov     x5, #0
    mov     x6, #0
    mov     x7, #0
    mov     x8, #0
    mov     x9, #0
    mov     x10, #0
    mov     x11, #0
    mov     x12, #0
    mov     x13, #0
    mov     x14, #0
    mov     x15, #0
    mov     x16, #0
    mov     x17, #0
    mov     x18, #0
    mov     x19, #0
    mov     x20, #0
    mov     x21, #0
    mov     x22, #0
    mov     x23, #0
    mov     x24, #0
    mov     x25, #0
    mov     x26, #0
    mov     x27, #0
    mov     x28, #0
    mov     x29, #0
    mov     x30, #0
    eret

// app_terminated(x0 = 0 exit / 1 fault, x1 = exit status or ESR)
.global app_terminated
app_terminated:
    ldr     x2, =__kstack_top
    mov     sp, x2
    mov     x19, x0
    mov     x20, x1
    cbnz    x19, 1f
    ldr     x0, =msg_exit
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_exit2
    bl      kputs
    and     x0, x20, #0xFF
    bl      kput_dec
    mov     w0, #10
    bl      kputc
    b       2f
1:  ldr     x0, =msg_killed
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_killed2
    bl      kputs
2:  bl      integrity_check
    cbz     x19, 3f                     // normal exit -> halt
    ldr     x0, =app_flags
    ldr     x0, [x0]
    tbz     x0, #0, 3f                  // not a restartable test app
    ldr     x0, =run_count
    ldr     x1, [x0]
    add     x1, x1, #1
    cmp     x1, #MAX_RUNS
    b.hs    3f
    str     x1, [x0]
    b       run_loop
3:  b       system_halt

// app_validate: check the embedded application header (MMU off).
app_validate:
    ldr     x0, =app_image
    ldr     x1, [x0]
    ldr     x2, =APP_MAGIC_LO
    cmp     x1, x2
    b.ne    8f
    ldr     x3, [x0, #APPH_ENTRY]
    ldr     x4, [x0, #APPH_RX_SIZE]
    ldr     x5, [x0, #APPH_RW_FILESZ]
    ldr     x6, [x0, #APPH_RW_MEMSZ]
    ldr     x7, [x0, #APPH_FLAGS]
    cmp     x4, #APPH_SIZE              // RX bytes in the image: at least the header
    b.lo    8f
    add     x11, x4, #0xFFF             // x11 = RX rounded up to whole pages
    and     x11, x11, #~0xFFF
    tst     x6, #0xFFF
    b.ne    8f
    cmp     x5, x6
    b.hi    8f
    ldr     x9, =(USER_GUARD - USER_BASE)
    cmp     x11, x9
    b.hi    8f
    sub     x10, x9, x11
    cmp     x6, x10
    b.hi    8f
    ldr     x9, =USER_BASE
    add     x10, x9, #APPH_SIZE
    cmp     x3, x10
    b.lo    8f
    add     x10, x9, x4
    cmp     x3, x10
    b.hs    8f
    tst     x3, #3
    b.ne    8f
    ldr     x9, =app_image_end
    sub     x9, x9, x0
    add     x10, x4, x5
    cmp     x9, x10
    b.lo    8f
    ldr     x9, =app_entry
    str     x3, [x9]
    ldr     x9, =app_rx_size
    str     x11, [x9]
    ldr     x9, =app_rx_filesz
    str     x4, [x9]
    ldr     x9, =app_rw_filesz
    str     x5, [x9]
    ldr     x9, =app_rw_memsz
    str     x6, [x9]
    ldr     x9, =app_flags
    str     x7, [x9]
    // copy name (max 16 chars), replacing non-printable bytes
    add     x1, x0, #APPH_NAME
    ldr     x2, =app_name
    mov     x3, #16
1:  ldrb    w4, [x1], #1
    cbz     w4, 3f
    cmp     w4, #32
    b.lo    2f
    cmp     w4, #126
    b.ls    4f
2:  mov     w4, #'?'
4:  strb    w4, [x2], #1
    subs    x3, x3, #1
    b.ne    1b
3:  strb    wzr, [x2]
    ret
8:  ldr     x0, =msg_badapp
    bl      kputs
    b       system_halt

// app_load: copy the application into the user region through the
// kernel-only alias window, zero the rest of the last code page, .bss and
// the stack, sync caches.
app_load:
    ldr     x0, =app_image
    ldr     x1, =USER_ALIAS
    ldr     x2, =app_rx_size
    ldr     x2, [x2]
    ldr     x3, =app_rx_filesz
    ldr     x3, [x3]
    sub     x6, x2, x3                  // padding to the end of the RX pages
1:  cbz     x3, 9f
    ldrb    w4, [x0], #1
    strb    w4, [x1], #1
    sub     x3, x3, #1
    b       1b
9:  cbz     x6, 2f
    strb    wzr, [x1], #1
    sub     x6, x6, #1
    b       9b
2:  ldr     x3, =app_rw_filesz          // x0 at RW data in the image, x1 at the RW pages
    ldr     x3, [x3]
    ldr     x5, =app_rw_memsz
    ldr     x5, [x5]
    sub     x5, x5, x3                  // bytes of .bss
3:  cbz     x3, 4f
    ldrb    w4, [x0], #1
    strb    w4, [x1], #1
    sub     x3, x3, #1
    b       3b
4:  cbz     x5, 5f
    strb    wzr, [x1], #1
    sub     x5, x5, #1
    b       4b
5:  ldr     x0, =(USER_STACK_BASE + USER_ALIAS_DELTA)
    ldr     x1, =(USER_STACK_TOP + USER_ALIAS_DELTA)
6:  str     xzr, [x0], #8
    cmp     x0, x1
    b.lo    6b
    // make the new code visible to instruction fetch
    ldr     x0, =USER_ALIAS
    add     x1, x0, x2
7:  dc      cvau, x0
    add     x0, x0, #64
    cmp     x0, x1
    b.lo    7b
    dsb     ish
    ic      iallu
    dsb     ish
    isb
    ret

// ------------------------------------------------------- integrity checks
// kernel_hash -> x0: FNV-1a (64-bit words) over kernel text, rodata
// (which includes the application image) and the translation tables.
kernel_hash:
    ldr     x2, =0xcbf29ce484222325
    ldr     x3, =0x100000001b3
    ldr     x0, =__kernel_start
    ldr     x1, =__rodata_end
1:  cmp     x0, x1
    b.hs    2f
    ldr     x4, [x0], #8
    eor     x2, x2, x4
    mul     x2, x2, x3
    b       1b
2:  ldr     x0, =__pt_start
    ldr     x1, =__pt_end
3:  cmp     x0, x1
    b.hs    4f
    ldr     x4, [x0], #8
    eor     x2, x2, x4
    mul     x2, x2, x3
    b       3b
4:  mov     x0, x2
    ret

integrity_baseline:
    stp     x29, x30, [sp, #-16]!
    ldr     x1, =kernel_canary
    ldr     x2, =0x5AFEC0DE5AFEC0DE
    str     x2, [x1]
    bl      kernel_hash
    ldr     x1, =base_hash
    str     x0, [x1]
    ldr     x1, =base_regs
    mrs     x2, sctlr_el1
    mrs     x3, vbar_el1
    stp     x2, x3, [x1, #0]
    mrs     x2, ttbr0_el1
    mrs     x3, tcr_el1
    stp     x2, x3, [x1, #16]
    mrs     x2, mair_el1
    mrs     x3, cpacr_el1
    stp     x2, x3, [x1, #32]
    ldp     x29, x30, [sp], #16
    ret

integrity_check:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    bl      kernel_hash
    mov     x19, x0
    ldr     x1, =base_hash
    ldr     x1, [x1]
    cmp     x0, x1
    b.ne    9f
    ldr     x1, =kernel_canary
    ldr     x1, [x1]
    ldr     x2, =0x5AFEC0DE5AFEC0DE
    cmp     x1, x2
    b.ne    9f
    ldr     x1, =base_regs
    ldp     x2, x3, [x1, #0]
    mrs     x4, sctlr_el1
    cmp     x2, x4
    b.ne    9f
    mrs     x4, vbar_el1
    cmp     x3, x4
    b.ne    9f
    ldp     x2, x3, [x1, #16]
    mrs     x4, ttbr0_el1
    cmp     x2, x4
    b.ne    9f
    mrs     x4, tcr_el1
    cmp     x3, x4
    b.ne    9f
    ldp     x2, x3, [x1, #32]
    mrs     x4, mair_el1
    cmp     x2, x4
    b.ne    9f
    mrs     x4, cpacr_el1
    cmp     x3, x4
    b.ne    9f
    ldr     x0, =msg_integ_ok
    bl      kputs
    mov     x0, x19
    bl      kput_hex
    ldr     x0, =msg_integ_ok2
    bl      kputs
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret
9:  ldr     x0, =msg_integ_bad
    bl      kputs
    b       system_halt

// system_halt: report, then arm the H616 watchdog for a whole-system reset
// (shortest interval, 0.5 s). Real board: the SoC resets and the boot ROM
// starts again. QEMU orangepi-zero2: a guest reset, so with -no-reboot
// QEMU exits.
.global system_halt
system_halt:
    ldr     x0, =msg_halt
    bl      kputs
    bl      uart_flush
    ldr     x1, =WDOG_BASE
    mov     w2, #1
    str     w2, [x1, #WDOG_CFG]          // reset the whole system
    str     w2, [x1, #WDOG_MODE]         // enable, interval 0.5 s
1:  wfe
    b       1b

.section .rodata
msg_kinit:    .asciz "Kernel initialized\n  EL1 kernel (ARM64 assembly), exception vectors at "
msg_kinit2:   .asciz ", system calls: read(63) write(64) exit(93)\n"
msg_mmu:      .asciz "Memory protection enabled\n  MMU on, SCTLR_EL1="
msg_mmu2:     .asciz ": kernel pages EL1-only, W^X, peripherals EL1-only, user pages isolated\n"
msg_mmu_fail: .asciz "ERROR: MMU did not enable\n"
msg_ustart:   .asciz "User application started\n  '"
msg_ustart2:  .asciz "' at EL0 (unprivileged), entry "
msg_ustart3:  .asciz "\n"
msg_restart:  .asciz "[kernel] starting '"
msg_restart2: .asciz "' again, run "
msg_restart3: .asciz "\n"
msg_exit:     .asciz "[kernel] '"
msg_exit2:    .asciz "' exited with status "
msg_killed:   .asciz "[kernel] '"
msg_killed2:  .asciz "' was terminated; kernel continues\n"
msg_badapp:   .asciz "ERROR: embedded application image is invalid\n"
msg_integ_ok: .asciz "[kernel] integrity check passed: code/rodata/page-table hash "
msg_integ_ok2: .asciz ", control registers and canary unchanged\n"
msg_integ_bad: .asciz "[kernel] INTEGRITY CHECK FAILED\n"
msg_halt:     .asciz "System halted.\n"

.section .bss.canary, "aw", %nobits
.balign 8
.global kernel_canary
kernel_canary:  .skip 8

.section .bss, "aw", %nobits
.balign 8
.global app_entry, app_rx_size, app_rx_filesz, app_rw_filesz, app_rw_memsz, app_flags, app_name
boot_el:        .skip 8
run_count:      .skip 8
app_entry:      .skip 8
app_rx_size:    .skip 8
app_rx_filesz:  .skip 8
app_rw_filesz:  .skip 8
app_rw_memsz:   .skip 8
app_flags:      .skip 8
base_hash:      .skip 8
base_regs:      .skip 48
app_name:       .skip 24
