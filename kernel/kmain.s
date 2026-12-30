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
    msr     cpacr_el1, xzr              // FP/SIMD disabled at EL0 and EL1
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
.ifdef I2S_LLM
    bl      model_validate              // MMU still off: model file at MODEL_BASE
.endif
    bl      timer_init                  // MMU still off: local interrupt controller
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

    bl      timer_report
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
.ifdef I2S_LLM
    bl      fp_setup                    // FP/SIMD only for apps that ask for it
.endif
    mov     x0, x19
    ldr     x1, =USER_STACK_TOP
    msr     sp_el0, x1
    ldr     x1, =app_entry
    ldr     x1, [x1]
    msr     elr_el1, x1
    msr     spsr_el1, xzr               // EL0t, AArch64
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
    cbz     x4, 8f
    tst     x4, #0xFFF
    b.ne    8f
    tst     x6, #0xFFF
    b.ne    8f
    cmp     x5, x6
    b.hi    8f
    ldr     x9, =(USER_GUARD - USER_BASE)
    cmp     x4, x9
    b.hi    8f
    sub     x10, x9, x4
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
// kernel-only alias window, zero .bss and the stack, sync caches.
app_load:
    ldr     x0, =app_image
    ldr     x1, =USER_ALIAS
    ldr     x2, =app_rx_size
    ldr     x2, [x2]
    mov     x3, x2
1:  cbz     x3, 2f
    ldrb    w4, [x0], #1
    strb    w4, [x1], #1
    sub     x3, x3, #1
    b       1b
2:  ldr     x3, =app_rw_filesz          // x0, x1 now at start of RW data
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
.ifdef I2S_LLM
    ldr     x0, =model_ok               // fresh, zeroed arena for every run
    ldr     x0, [x0]
    cbz     x0, 9f
    ldr     x0, =ARENA_BASE
    ldr     x1, =(ARENA_BASE + ARENA_SIZE)
8:  stp     xzr, xzr, [x0], #16
    stp     xzr, xzr, [x0], #16
    cmp     x0, x1
    b.lo    8b
    dsb     ish
9:
.endif
    ret

.ifdef I2S_LLM
// ------------------------------------------------------- language model
// model_validate: if the application asks for the model (APPF_MODEL), check
// the model file at MODEL_BASE: magic, sizes inside the file and inside
// MODEL_MAX, 8-byte padded, FNV-1a over its 64-bit words. Sets model_ok and
// model_size. A missing or damaged model leaves model_ok = 0: nothing is
// mapped and the application is told so by SYS_I2S_MODEL.
model_validate:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    ldr     x0, =app_flags
    ldr     x0, [x0]
    tbz     x0, #2, 7f                  // APPF_MODEL not set
    ldr     x19, =MODEL_BASE
    ldr     x1, [x19]
    ldr     x2, =MODEL_MAGIC
    cmp     x1, x2
    b.ne    8f
    ldr     x20, [x19, #MH_SIZE]
    cmp     x20, #MODEL_HDR_SIZE
    b.ls    8f
    ldr     x2, =MODEL_MAX
    cmp     x20, x2
    b.hi    8f
    tst     x20, #7
    b.ne    8f
    ldr     x3, [x19, #MH_CKPT_OFF]     // checkpoint and tokenizer must lie
    ldr     x4, [x19, #MH_CKPT_SIZE]    // after the header, inside the file
    cmp     x3, #MODEL_HDR_SIZE
    b.lo    8f
    adds    x5, x3, x4
    b.cs    8f
    cmp     x5, x20
    b.hi    8f
    ldr     x3, [x19, #MH_TOK_OFF]
    ldr     x4, [x19, #MH_TOK_SIZE]
    cmp     x3, #MODEL_HDR_SIZE
    b.lo    8f
    adds    x5, x3, x4
    b.cs    8f
    cmp     x5, x20
    b.hi    8f
    ldr     x2, =0xcbf29ce484222325
    ldr     x3, =0x100000001b3
    add     x0, x19, #MODEL_HDR_SIZE
    add     x1, x19, x20
1:  cmp     x0, x1
    b.hs    2f
    ldr     x4, [x0], #8
    eor     x2, x2, x4
    mul     x2, x2, x3
    b       1b
2:  ldr     x4, [x19, #MH_HASH]
    cmp     x2, x4
    b.ne    8f
    ldr     x0, =model_size
    str     x20, [x0]
    mov     x0, #1
    ldr     x1, =model_ok
    str     x0, [x1]
    ldr     x0, =msg_model
    bl      kputs
    add     x0, x19, #MH_NAME           // name: printable characters only
    mov     x20, #32
3:  ldrb    w1, [x0], #1
    cbz     w1, 4f
    cmp     w1, #32
    b.lo    4f
    cmp     w1, #126
    b.hi    4f
    stp     x0, x20, [sp, #-16]!
    mov     w0, w1
    bl      kputc
    ldp     x0, x20, [sp], #16
    subs    x20, x20, #1
    b.ne    3b
4:  ldr     x0, =msg_model2
    bl      kputs
    ldr     x0, =model_size
    ldr     x0, [x0]
    bl      kput_dec
    ldr     x0, =msg_model3
    bl      kputs
    ldr     x0, [x19, #MH_HASH]
    bl      kput_hex
    ldr     x0, =msg_model4
    bl      kputs
    b       7f
8:  ldr     x0, =msg_nomodel
    bl      kputs
7:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// fp_setup: CPACR_EL1.FPEN = 0b11 for an application with APPF_FP (the
// kernel itself never uses FP/SIMD registers), with all FP/SIMD registers
// and FPCR/FPSR cleared; otherwise FP/SIMD stays trapped.
fp_setup:
    ldr     x0, =app_flags
    ldr     x0, [x0]
    tbz     x0, #1, 1f
    mov     x0, #(3 << 20)
    msr     cpacr_el1, x0
    isb
    movi    v0.2d, #0
    movi    v1.2d, #0
    movi    v2.2d, #0
    movi    v3.2d, #0
    movi    v4.2d, #0
    movi    v5.2d, #0
    movi    v6.2d, #0
    movi    v7.2d, #0
    movi    v8.2d, #0
    movi    v9.2d, #0
    movi    v10.2d, #0
    movi    v11.2d, #0
    movi    v12.2d, #0
    movi    v13.2d, #0
    movi    v14.2d, #0
    movi    v15.2d, #0
    movi    v16.2d, #0
    movi    v17.2d, #0
    movi    v18.2d, #0
    movi    v19.2d, #0
    movi    v20.2d, #0
    movi    v21.2d, #0
    movi    v22.2d, #0
    movi    v23.2d, #0
    movi    v24.2d, #0
    movi    v25.2d, #0
    movi    v26.2d, #0
    movi    v27.2d, #0
    movi    v28.2d, #0
    movi    v29.2d, #0
    movi    v30.2d, #0
    movi    v31.2d, #0
    msr     fpcr, xzr
    msr     fpsr, xzr
    ret
1:  msr     cpacr_el1, xzr
    isb
    ret
.endif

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
    str     x2, [x1, #32]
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
    ldr     x2, [x1, #32]
    mrs     x4, mair_el1
    cmp     x2, x4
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

// system_halt: report, then ask the BCM2837 power manager to halt.
// Real Pi: the firmware sees the "halt" partition and stays off.
// QEMU raspi3b: this is a guest reset, so with -no-reboot QEMU exits.
.global system_halt
system_halt:
    ldr     x0, =msg_halt
    bl      kputs
    bl      uart_flush
    ldr     x1, =PM_BASE
    ldr     w2, [x1, #PM_RSTS]
    ldr     w3, =(PM_PASSWORD | 0x555)
    orr     w2, w2, w3
    str     w2, [x1, #PM_RSTS]
    ldr     w2, =(PM_PASSWORD | 10)
    str     w2, [x1, #PM_WDOG]
    ldr     w2, [x1, #PM_RSTC]
    and     w2, w2, #0xFFFFFFCF
    ldr     w3, =(PM_PASSWORD | 0x20)
    orr     w2, w2, w3
    str     w2, [x1, #PM_RSTC]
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
.ifdef I2S_LLM
msg_model:    .asciz "Model file checked\n  '"
msg_model2:   .asciz "', "
msg_model3:   .asciz " bytes at 0x08000000, checksum "
msg_model4:   .asciz ", mapped read-only for the application\n"
msg_nomodel:  .asciz "No valid model file at 0x08000000 (missing or damaged): nothing mapped\n"
.endif

.section .bss.canary, "aw", %nobits
.balign 8
.global kernel_canary
kernel_canary:  .skip 8

.section .bss, "aw", %nobits
.balign 8
.global app_entry, app_rx_size, app_rw_filesz, app_rw_memsz, app_flags, app_name, tty_last_cr
boot_el:        .skip 8
run_count:      .skip 8
app_entry:      .skip 8
app_rx_size:    .skip 8
app_rw_filesz:  .skip 8
app_rw_memsz:   .skip 8
app_flags:      .skip 8
.ifdef I2S_LLM
.global model_ok, model_size
model_ok:       .skip 8
model_size:     .skip 8
.endif
base_hash:      .skip 8
base_regs:      .skip 40
app_name:       .skip 24
tty_last_cr:    .skip 8
