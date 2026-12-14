// calc.s - Layer 4: interactive signed-integer calculator (EL0).
//
// Input:  <integer> <op> <integer>, op one of + - * /, spaces optional.
// Range:  signed 64-bit, -9223372036854775808 .. 9223372036854775807.
// Division truncates toward zero (like ARM SDIV); the remainder is dropped.
// Errors: invalid input, number out of range, overflow, division by zero.
// Commands: help, exit (or quit). Ctrl-D on an empty line also exits.
// All I/O goes through the kernel's read/write system calls.

.include "app.inc"

.equ LINE_MAX, 128

APP_HEADER _app_start, 1, "calculator"     // flag 1: restart after a fault

.section .text
.global _app_start
_app_start:
    ldr     x0, =msg_banner
    bl      u_puts
main_loop:
    ldr     x0, =msg_prompt
    bl      u_puts
    ldr     x0, =linebuf
    mov     x1, #LINE_MAX
    bl      u_read
    cmp     x0, #0
    b.eq    at_eof
    b.lt    read_failed
    mov     x19, x0
    ldr     x20, =linebuf
    sub     x1, x19, #1
    ldrb    w2, [x20, x1]
    cmp     w2, #10
    b.eq    1f
drain:                                  // line longer than the buffer
    ldr     x0, =drainbuf
    mov     x1, #LINE_MAX
    bl      u_read
    cmp     x0, #0
    b.le    at_eof
    ldr     x1, =drainbuf
    sub     x2, x0, #1
    ldrb    w3, [x1, x2]
    cmp     w3, #10
    b.ne    drain
    ldr     x0, =msg_too_long
    bl      u_puts
    b       main_loop
1:  mov     x0, x20
    sub     x1, x19, #1
    bl      process_line
    b       main_loop
at_eof:
    ldr     x0, =msg_nl
    bl      u_puts
    mov     x0, #0
    bl      u_exit
read_failed:
    mov     x0, #1
    bl      u_exit

// process_line(x0 = text, x1 = length without newline)
process_line:
    stp     x29, x30, [sp, #-64]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    mov     x19, x0                     // p
    add     x20, x0, x1                 // end
1:  cmp     x20, x19                    // trim trailing blanks
    b.ls    2f
    ldurb   w2, [x20, #-1]
    cmp     w2, #' '
    b.eq    3f
    cmp     w2, #9
    b.ne    2f
3:  sub     x20, x20, #1
    b       1b
2:  mov     x0, x19
    mov     x1, x20
    bl      skip_blanks
    mov     x19, x0
    cmp     x19, x20
    b.eq    done                        // empty line

    sub     x21, x20, x19
    mov     x0, x19
    mov     x1, x21
    ldr     x2, =kw_exit
    bl      word_eq
    cbnz    x0, cmd_exit
    mov     x0, x19
    mov     x1, x21
    ldr     x2, =kw_quit
    bl      word_eq
    cbnz    x0, cmd_exit
    mov     x0, x19
    mov     x1, x21
    ldr     x2, =kw_help
    bl      word_eq
    cbnz    x0, cmd_help
.ifdef CRASH_TEST
    // Test builds only (crashtest.img, never released): "crash" makes the
    // calculator read kernel memory, to show the kernel survives and
    // restarts it.
    mov     x0, x19
    mov     x1, x21
    ldr     x2, =kw_crash
    bl      word_eq
    cbz     x0, 1f
    mov     x0, #0x80000
    ldr     x0, [x0]
1:
.endif

    mov     x0, x19                     // first operand
    mov     x1, x20
    bl      parse_int
    cmp     x0, #1
    b.eq    err_invalid
    b.hi    err_range
    mov     x21, x1                     // a
    mov     x0, x2
    mov     x1, x20
    bl      skip_blanks
    cmp     x0, x20
    b.hs    err_invalid
    ldrb    w22, [x0], #1               // operator
    cmp     w22, #'+'
    b.eq    4f
    cmp     w22, #'-'
    b.eq    4f
    cmp     w22, #'*'
    b.eq    4f
    cmp     w22, #'/'
    b.ne    err_invalid
4:  mov     x1, x20
    bl      skip_blanks
    mov     x1, x20
    bl      parse_int                   // second operand
    cmp     x0, #1
    b.eq    err_invalid
    b.hi    err_range
    mov     x23, x1                     // b
    mov     x0, x2
    mov     x1, x20
    bl      skip_blanks
    cmp     x0, x20
    b.ne    err_invalid                 // trailing characters

    cmp     w22, #'+'
    b.ne    5f
    adds    x24, x21, x23
    b.vs    err_overflow
    b       print_result
5:  cmp     w22, #'-'
    b.ne    6f
    subs    x24, x21, x23
    b.vs    err_overflow
    b       print_result
6:  cmp     w22, #'*'
    b.ne    7f
    mul     x24, x21, x23
    smulh   x2, x21, x23
    cmp     x2, x24, asr #63            // high half must be the sign of low
    b.ne    err_overflow
    b       print_result
7:  cbz     x23, err_divzero
    ldr     x2, =0x8000000000000000
    cmp     x21, x2
    b.ne    8f
    cmn     x23, #1
    b.eq    err_overflow                // INT64_MIN / -1
8:  sdiv    x24, x21, x23
print_result:
    mov     x0, x24
    bl      u_put_dec
    ldr     x0, =msg_nl
    bl      u_puts
    b       done
err_invalid:
    ldr     x0, =msg_invalid
    b       say
err_range:
    ldr     x0, =msg_range
    b       say
err_overflow:
    ldr     x0, =msg_overflow
    b       say
err_divzero:
    ldr     x0, =msg_divzero
say:
    bl      u_puts
done:
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret
cmd_help:
    ldr     x0, =msg_help
    b       say
cmd_exit:
    ldr     x0, =msg_bye
    bl      u_puts
    mov     x0, #0
    bl      u_exit

// skip_blanks(x0 = p, x1 = end) -> x0 = first non-blank (or end)
skip_blanks:
1:  cmp     x0, x1
    b.hs    2f
    ldrb    w2, [x0]
    cmp     w2, #' '
    b.eq    3f
    cmp     w2, #9
    b.ne    2f
3:  add     x0, x0, #1
    b       1b
2:  ret

// word_eq(x0 = p, x1 = len, x2 = NUL-terminated keyword) -> x0 = 1 if equal
word_eq:
1:  ldrb    w3, [x2], #1
    cbz     w3, 2f
    cbz     x1, 3f
    ldrb    w4, [x0], #1
    sub     x1, x1, #1
    cmp     w3, w4
    b.ne    3f
    b       1b
2:  cbnz    x1, 3f
    mov     x0, #1
    ret
3:  mov     x0, #0
    ret

// parse_int(x0 = p, x1 = end) -> x0 = status (0 ok, 1 invalid, 2 out of
// range), x1 = value, x2 = position after the number.
// Accepts an optional sign followed by decimal digits.
parse_int:
    mov     x2, x0
    mov     x5, #0                      // negative?
    cmp     x2, x1
    b.hs    9f
    ldrb    w3, [x2]
    cmp     w3, #'-'
    b.ne    1f
    mov     x5, #1
    add     x2, x2, #1
    b       2f
1:  cmp     w3, #'+'
    b.ne    2f
    add     x2, x2, #1
2:  cmp     x2, x1
    b.hs    9f
    ldrb    w3, [x2]
    sub     w3, w3, #'0'
    cmp     w3, #9
    b.hi    9f                          // a digit must follow the sign
    mov     x4, #0                      // magnitude
    ldr     x6, =0x7FFFFFFFFFFFFFFF
    add     x6, x6, x5                  // largest magnitude allowed
    ldr     x7, =922337203685477580     // (2^63) / 10, rounded down
    mov     x9, #10
3:  cmp     x2, x1
    b.hs    4f
    ldrb    w3, [x2]
    sub     w3, w3, #'0'
    cmp     w3, #9
    b.hi    4f
    cmp     x4, x7
    b.hi    8f
    mul     x4, x4, x9
    sub     x8, x6, x3
    cmp     x4, x8
    b.hi    8f
    add     x4, x4, x3
    add     x2, x2, #1
    b       3b
4:  cbz     x5, 5f
    neg     x4, x4
5:  mov     x1, x4
    mov     x0, #0
    ret
8:  mov     x0, #2
    ret
9:  mov     x0, #1
    ret

.section .rodata
msg_banner:
    .ascii  "\nAssembly Calculator\n"
    .ascii  "Enter <integer> <+ - * /> <integer>, for example 25 * 16.\n"
    .asciz  "Type help for details, exit to quit.\n\n"
msg_prompt:   .asciz "> "
msg_nl:       .asciz "\n"
msg_bye:      .asciz "Goodbye.\n"
msg_invalid:  .asciz "Error: invalid input (expected <integer> <+ - * /> <integer>)\n"
msg_range:    .asciz "Error: number out of range (signed 64-bit integers only)\n"
msg_overflow: .asciz "Error: integer overflow (result outside signed 64-bit range)\n"
msg_divzero:  .asciz "Error: division by zero\n"
msg_too_long: .asciz "Error: input too long (max 127 characters)\n"
msg_help:
    .ascii  "Operations: + - * / on signed 64-bit integers\n"
    .ascii  "Range: -9223372036854775808 to 9223372036854775807\n"
    .ascii  "Division truncates toward zero: 7 / 2 = 3, -7 / 2 = -3\n"
    .ascii  "Overflow and division by zero are reported, never wrapped\n"
    .asciz  "Commands: help, exit\n"
kw_exit: .asciz "exit"
kw_quit: .asciz "quit"
kw_help: .asciz "help"
.ifdef CRASH_TEST
kw_crash: .asciz "crash"
.endif

.section .bss
.balign 16
linebuf:  .skip LINE_MAX
drainbuf: .skip LINE_MAX
