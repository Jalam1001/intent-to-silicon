// calc.s - Intent to Silicon v0.3, Orange Pi Zero 2 (H616): layer 3, the
// calculator. AArch64 port of the v0.2 K230 calculator, same features.
//
// An EL0 application with a text user interface drawn with ANSI escape
// sequences on the serial console. It reads keys through the kernel's read
// system call and draws through write; it has no other way to reach the
// hardware. Arithmetic is IEEE 754 double precision on the Cortex-A53 FPU.
//
// Keys: printable characters edit the input line, Enter evaluates, Backspace
// deletes, Up recalls the last input, Ctrl-U clears the line, Ctrl-L redraws,
// ? shows help. Commands: help, clear (c), ac, ms, mr, mc, m+, m-, exit (q).
// The main loop keeps its state in x19-x22; helpers follow AAPCS64.

.include "calc.inc"

.equ INNER,    38                       // box width between the borders
.equ TEXTW,    36                       // text width (one space margin each side)
.equ MAXIN,    48                       // input line limit
.equ HIST_N,   8                        // history entries kept
.equ HIST_SHOW, 6                       // history lines shown
.equ HIST_ESZ, 64                       // bytes per entry: 40 expression + 24 result
.equ HIST_RES, 40

.macro LA reg, sym
    adrp    \reg, \sym
    add     \reg, \reg, :lo12:\sym
.endm

APP_HEADER _app_start, 1, "calculator"

.section .text
.global _app_start, calc_ans, calc_mem
_app_start:
    LA      x0, s_clear_all
    bl      u_puts
    bl      draw_screen

main_loop:
    bl      u_getc
    tbnz    x0, #63, main_loop
key:
    mov     x19, x0
    LA      x9, last_cr                 // CR LF counts as one Enter
    ldr     x10, [x9]
    str     xzr, [x9]
    cmp     x19, #10
    b.ne    1f
    cbnz    x10, main_loop
    b       k_enter
1:  cmp     x19, #13
    b.ne    2f
    mov     x10, #1
    str     x10, [x9]
    b       k_enter
2:  cmp     x19, #0x7F
    b.eq    k_backspace
    cmp     x19, #0x08
    b.eq    k_backspace
    cmp     x19, #0x15                  // Ctrl-U
    b.eq    k_clearline
    cmp     x19, #0x03                  // Ctrl-C
    b.eq    k_clearline
    cmp     x19, #0x0C                  // Ctrl-L
    b.eq    k_redraw
    cmp     x19, #0x1B
    b.eq    k_escape
    cmp     x19, #'?'
    b.eq    k_help
    cmp     x19, #0x20
    b.lo    main_loop                   // other control keys: ignored
    cmp     x19, #0x7E
    b.hi    main_loop
    // printable: append (lower case) and echo
    LA      x9, inlen
    ldr     x10, [x9]
    cmp     x10, #MAXIN
    b.lo    3f
    mov     x0, #0x07                   // line full: bell
    bl      u_putraw
    b       main_loop
3:  sub     x11, x19, #'A'
    cmp     x11, #26
    b.hs    4f
    add     x19, x19, #('a' - 'A')
4:  LA      x11, inbuf
    add     x11, x11, x10
    strb    w19, [x11]
    strb    wzr, [x11, #1]
    add     x10, x10, #1
    str     x10, [x9]
    mov     x0, x19
    bl      u_putraw
    b       main_loop

k_backspace:
    LA      x9, inlen
    ldr     x10, [x9]
    cbz     x10, main_loop
    sub     x10, x10, #1
    str     x10, [x9]
    LA      x11, inbuf
    strb    wzr, [x11, x10]
    LA      x0, s_bs
    bl      u_puts
    b       main_loop

k_clearline:
    bl      clear_input
    bl      draw_prompt
    b       main_loop

k_redraw:
    LA      x0, s_clear_all
    bl      u_puts
    bl      draw_screen
    b       main_loop

k_help:
    bl      show_help
    b       main_loop

// Escape: ESC [ A (Up) recalls the last input, ESC [ B (Down) clears the
// line, other sequences are ignored. ESC then any other key clears the line
// and that key is handled normally.
k_escape:
    bl      u_getc
    cmp     x0, #'['
    b.eq    1f
    cmp     x0, #'O'
    b.eq    1f
    mov     x20, x0
    bl      clear_input
    bl      draw_prompt
    mov     x0, x20
    b       key
1:  bl      u_getc                      // parameters, then the final byte
    cmp     x0, #0x40
    b.lo    1b
    cmp     x0, #'A'
    b.eq    2f
    cmp     x0, #'B'
    b.eq    k_clearline
    b       main_loop
2:  LA      x0, inbuf                   // Up: recall the last input
    LA      x1, last_line
    mov     x2, #MAXIN
    bl      str_copy
    LA      x9, inlen
    str     x0, [x9]
    bl      draw_prompt
    b       main_loop

// ---------------------------------------------------------------- Enter
k_enter:
    LA      x0, inbuf                   // trim spaces at both ends
    bl      trim
    mov     x20, x0                     // x20 = start, x21 = length
    mov     x21, x1
    cbz     x21, done_line
    strb    wzr, [x20, x21]
    LA      x0, last_line
    mov     x1, x20
    mov     x2, #MAXIN
    bl      str_copy
    // commands
    LA      x22, commands
1:  ldr     x1, [x22]
    cbz     x1, expression
    mov     x0, x20
    bl      str_eq
    cbnz    x0, 2f
    add     x22, x22, #16
    b       1b
2:  ldr     x9, [x22, #8]
    blr     x9
    b       done_line

expression:
    // Starting with an operator continues from the last result.
    LA      x0, exprbuf
    ldrb    w9, [x20]
    LA      x10, s_contops
3:  ldrb    w11, [x10]
    cbz     w11, 5f
    cmp     w9, w11
    b.eq    4f
    add     x10, x10, #1
    b       3b
4:  LA      x12, have_ans
    ldr     x12, [x12]
    cbz     x12, 5f
    LA      x1, s_ans
    mov     x2, #8
    bl      str_copy
    LA      x0, exprbuf
    add     x0, x0, #3
5:  mov     x1, x20
    mov     x2, #MAXIN
    bl      str_copy
    LA      x0, disp_expr
    LA      x1, exprbuf
    mov     x2, #63
    bl      str_copy
    LA      x0, exprbuf
    bl      eval
    cbnz    x0, 6f
    LA      x9, calc_ans
    str     d0, [x9]
    bl      set_have_ans
    LA      x0, disp_res
    bl      fmt_double
    bl      set_kind_result
    bl      hist_push
    b       done_line
6:  bl      set_error
done_line:
    bl      clear_input
    bl      draw_screen
    b       main_loop

// clear_input(): empty the input line
clear_input:
    LA      x9, inlen
    str     xzr, [x9]
    LA      x9, inbuf
    strb    wzr, [x9]
    ret

set_have_ans:
    LA      x9, have_ans
    mov     x10, #1
    str     x10, [x9]
    ret

set_kind_result:
    LA      x9, disp_kind
    mov     x10, #1
    str     x10, [x9]
    ret

// set_error(x0 = code, x1 = position): error text into disp_res
set_error:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    mov     x19, x0
    mov     x20, x1
    LA      x9, disp_kind
    mov     x10, #2
    str     x10, [x9]
    cmp     x19, #E_COUNT
    b.lo    1f
    mov     x19, #E_SYNTAX
1:  LA      x9, err_msgs
    ldr     x1, [x9, x19, lsl #3]
    LA      x0, disp_res
    mov     x2, #40
    bl      str_copy                    // x0 = length
    cmp     x19, #E_SYNTAX              // these three say where
    b.eq    2f
    cmp     x19, #E_NAME
    b.eq    2f
    cmp     x19, #E_PAREN
    b.ne    3f
2:  LA      x9, disp_res
    add     x2, x9, x0
    mov     x0, x20
    bl      put_digits_at
    strb    wzr, [x0]
3:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// put_digits_at(x0 = value, x2 = out) -> x0 = end (no NUL). Leaf.
put_digits_at:
    mov     x10, #10
    mov     x11, #1                     // divisor
1:  mul     x12, x11, x10
    cmp     x12, x0
    b.hi    2f
    mov     x11, x12
    b       1b
2:  udiv    x12, x0, x11
    msub    x0, x12, x11, x0
    add     w12, w12, #'0'
    strb    w12, [x2], #1
    udiv    x11, x11, x10
    cbnz    x11, 2b
    mov     x0, x2
    ret

// hist_push(): add disp_expr = disp_res to the history ring
hist_push:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    LA      x9, hist_count
    ldr     x10, [x9]
    and     x11, x10, #(HIST_N - 1)
    add     x10, x10, #1
    str     x10, [x9]
    LA      x19, history
    add     x19, x19, x11, lsl #6
    mov     x0, x19
    LA      x1, disp_expr
    mov     x2, #(HIST_RES - 1)
    bl      str_copy
    add     x0, x19, #HIST_RES
    LA      x1, disp_res
    mov     x2, #(HIST_ESZ - HIST_RES - 1)
    bl      str_copy
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------- commands
cmd_help:
    b       show_help

cmd_exit:
    LA      x0, s_bye
    bl      u_puts
    mov     x0, #0
    bl      u_exit

cmd_allclear:
    LA      x9, calc_mem
    str     xzr, [x9]
cmd_clear:
    LA      x9, hist_count
    str     xzr, [x9]
    LA      x9, disp_kind
    str     xzr, [x9]
    LA      x9, have_ans
    str     xzr, [x9]
    LA      x9, calc_ans
    str     xzr, [x9]
    LA      x9, disp_expr
    strb    wzr, [x9]
    ret

cmd_mc:
    LA      x9, calc_mem
    str     xzr, [x9]
    ret

cmd_mr:
    stp     x29, x30, [sp, #-16]!
    LA      x9, calc_mem
    ldr     d0, [x9]
    LA      x9, calc_ans
    str     d0, [x9]
    bl      set_have_ans
    LA      x0, disp_res
    bl      fmt_double
    bl      set_kind_result
    LA      x0, disp_expr
    LA      x1, s_mr
    mov     x2, #8
    bl      str_copy
    ldp     x29, x30, [sp], #16
    ret

cmd_ms:
    mov     x0, #0
    b       mem_op
cmd_mplus:
    mov     x0, #1
    b       mem_op
cmd_mminus:
    mov     x0, #2
// mem_op(x0 = 0 store, 1 add, 2 subtract) using the last result
mem_op:
    stp     x29, x30, [sp, #-16]!
    LA      x9, have_ans
    ldr     x9, [x9]
    cbnz    x9, 1f
    mov     x0, #E_NORESULT
    mov     x1, #0
    bl      set_error
    b       9f
1:  LA      x9, calc_ans
    ldr     d16, [x9]
    LA      x10, calc_mem
    ldr     d17, [x10]
    cbz     x0, 2f
    cmp     x0, #1
    b.eq    3f
    fsub    d16, d17, d16
    b       2f
3:  fadd    d16, d17, d16
2:  fabs    d18, d16
    ldr     d19, C_INF_C
    fcmp    d18, d19
    b.mi    4f                          // finite: store it
    mov     x0, #E_OVERFLOW
    mov     x1, #0
    bl      set_error
    b       9f
4:  str     d16, [x10]
9:  ldp     x29, x30, [sp], #16
    ret

// ---------------------------------------------------------------- drawing
// draw_screen(): the whole calculator, then the prompt.
draw_screen:
    stp     x29, x30, [sp, #-48]!
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]
    LA      x0, s_home
    bl      u_puts
    LA      x0, s_top
    bl      hline
    LA      x0, s_title
    mov     x1, #0
    LA      x2, s_sty_title
    bl      box_text
    LA      x0, s_mid
    bl      hline
    // status line: memory
    LA      x9, calc_mem
    ldr     x10, [x9]
    lsl     x10, x10, #1                // +0 and -0 both count as empty
    cbz     x10, 1f
    LA      x0, linebuf
    LA      x1, s_mlabel
    mov     x2, #8
    bl      str_copy
    LA      x9, calc_mem
    ldr     d0, [x9]
    LA      x0, linebuf
    add     x0, x0, #4
    bl      fmt_double
    LA      x0, linebuf
    mov     x1, #0
    LA      x2, s_sty_mem
    bl      box_text
    b       2f
1:  LA      x0, s_empty
    mov     x1, #0
    mov     x2, #0
    bl      box_text
2:  // expression line
    LA      x0, disp_expr
    mov     x1, #1
    LA      x2, s_sty_dim
    bl      box_text
    // result line
    LA      x9, disp_kind
    ldr     x9, [x9]
    cmp     x9, #1
    b.eq    3f
    cmp     x9, #2
    b.eq    4f
    LA      x0, s_zero_disp
    mov     x1, #1
    LA      x2, s_sty_result
    bl      box_text
    b       5f
3:  LA      x0, linebuf
    LA      x1, s_eq
    mov     x2, #4
    bl      str_copy
    LA      x0, linebuf
    add     x0, x0, #2
    LA      x1, disp_res
    mov     x2, #40
    bl      str_copy
    LA      x0, linebuf
    mov     x1, #1
    LA      x2, s_sty_result
    bl      box_text
    b       5f
4:  LA      x0, disp_res
    mov     x1, #1
    LA      x2, s_sty_error
    bl      box_text
5:  LA      x0, s_mid
    bl      hline
    LA      x0, s_histlabel
    mov     x1, #0
    LA      x2, s_sty_dim
    bl      box_text
    // history, newest first
    LA      x9, hist_count
    ldr     x19, [x9]                   // entries pushed
    mov     x20, #0                     // line number
6:  cmp     x20, #HIST_SHOW
    b.hs    9f
    cmp     x20, #HIST_N
    b.hs    8f
    cmp     x20, x19
    b.hs    8f
    sub     x10, x19, x20
    sub     x10, x10, #1
    and     x10, x10, #(HIST_N - 1)
    LA      x21, history
    add     x21, x21, x10, lsl #6
    LA      x0, linebuf
    mov     x1, x21
    mov     x2, #HIST_RES
    bl      str_copy
    LA      x9, linebuf
    add     x0, x9, x0
    LA      x1, s_eqsp
    mov     x2, #4
    bl      str_copy_at
    add     x1, x21, #HIST_RES
    mov     x2, #24
    bl      str_copy_at
    LA      x0, linebuf
    mov     x1, #0
    mov     x2, #0
    bl      box_text
    b       7f
8:  LA      x0, s_empty
    mov     x1, #0
    mov     x2, #0
    bl      box_text
7:  add     x20, x20, #1
    b       6b
9:  LA      x0, s_mid
    bl      hline
    LA      x0, s_keys1
    mov     x1, #0
    LA      x2, s_sty_dim
    bl      box_text
    LA      x0, s_keys2
    mov     x1, #0
    LA      x2, s_sty_dim
    bl      box_text
    LA      x0, s_bot
    bl      hline
    bl      draw_prompt
    LA      x0, s_endframe
    bl      u_puts
    ldr     x21, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// draw_prompt(): rewrite the input line in place
draw_prompt:
    stp     x29, x30, [sp, #-16]!
    LA      x0, s_prompt
    bl      u_puts
    LA      x0, inbuf
    bl      u_puts
    ldp     x29, x30, [sp], #16
    ret

// hline(x0 = spec: left corner, right corner as two NUL strings)
hline:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    mov     x19, x0
    LA      x0, s_sty_border
    bl      u_puts
    mov     x0, x19
    bl      u_puts
    mov     x20, #INNER
1:  LA      x0, s_horiz
    bl      u_puts
    subs    x20, x20, #1
    b.ne    1b
2:  ldrb    w9, [x19], #1               // skip to the right corner string
    cbnz    w9, 2b
    mov     x0, x19
    bl      u_puts
    LA      x0, s_eol
    bl      u_puts
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// box_text(x0 = ASCII text, x1 = 0 left / 1 right aligned, x2 = style or 0)
// One boxed line, TEXTW columns of text; longer text is cut with < or >.
box_text:
    stp     x29, x30, [sp, #-64]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    str     x23, [sp, #48]
    mov     x19, x0
    mov     x20, x1
    mov     x21, x2
    bl      str_len
    mov     x22, x0                     // length
    mov     x23, #0                     // cut marker: 0 none, '<' or '>'
    cmp     x22, #TEXTW
    b.ls    1f
    mov     x10, #(TEXTW - 1)
    cbz     x20, 2f
    sub     x11, x22, x10               // right aligned: keep the end
    add     x19, x19, x11
    mov     x23, #'<'
    mov     x22, x10
    b       1f
2:  mov     x23, #'>'
    mov     x22, x10
1:  LA      x0, s_vert_l
    bl      u_puts
    mov     x9, #TEXTW                  // padding before right-aligned text
    sub     x9, x9, x22
    cbz     x23, 3f
    sub     x9, x9, #1
3:  cbz     x20, 4f
    mov     x0, x9
    bl      spaces
4:  cbz     x21, 5f
    mov     x0, x21
    bl      u_puts
5:  cmp     x23, #'<'
    b.ne    6f
    mov     x0, x23
    bl      u_putraw
6:  mov     x0, x22                     // the text itself
    mov     x1, x19
    bl      put_n
    cmp     x23, #'>'
    b.ne    7f
    mov     x0, x23
    bl      u_putraw
7:  cbz     x21, 8f
    LA      x0, s_reset
    bl      u_puts
8:  cbnz    x20, 9f
    mov     x9, #TEXTW
    sub     x0, x9, x22
    cbz     x23, 10f
    sub     x0, x0, #1
10: bl      spaces
9:  LA      x0, s_vert_r
    bl      u_puts
    ldr     x23, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// spaces(x0 = count)
spaces:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
1:  cmp     x19, #0
    b.le    2f
    mov     x0, #' '
    bl      u_putraw
    sub     x19, x19, #1
    b       1b
2:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// put_n(x0 = count, x1 = text)
put_n:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    mov     x19, x0
    mov     x20, x1
1:  cbz     x19, 2f
    ldrb    w0, [x20], #1
    bl      u_putraw
    sub     x19, x19, #1
    b       1b
2:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// show_help(): help panel; any key returns
show_help:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    LA      x0, s_clear_all
    bl      u_puts
    LA      x0, s_top
    bl      hline
    LA      x19, help_lines
1:  ldr     x0, [x19], #8
    cbz     x0, 2f
    mov     x1, #0
    mov     x2, #0
    bl      box_text
    b       1b
2:  LA      x0, s_bot
    bl      hline
    LA      x0, s_anykey
    bl      u_puts
    bl      u_getc
    LA      x0, s_clear_all
    bl      u_puts
    bl      draw_screen
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------- strings
// str_len(x0) -> x0. Leaf.
str_len:
    mov     x9, x0
1:  ldrb    w10, [x9]
    cbz     w10, 2f
    add     x9, x9, #1
    b       1b
2:  sub     x0, x9, x0
    ret

// str_copy(x0 = dst, x1 = src, x2 = max chars) -> x0 = chars copied; NUL
// ends dst. Leaf.
str_copy:
    mov     x9, #0
1:  cmp     x9, x2
    b.hs    2f
    ldrb    w10, [x1, x9]
    cbz     w10, 2f
    strb    w10, [x0, x9]
    add     x9, x9, #1
    b       1b
2:  strb    wzr, [x0, x9]
    mov     x0, x9
    ret

// str_copy_at(x0 = dst, x1 = src, x2 = max) -> x0 = new end (NUL written)
str_copy_at:
    mov     x13, x0
    stp     x29, x30, [sp, #-16]!
    bl      str_copy
    add     x0, x13, x0
    ldp     x29, x30, [sp], #16
    ret

// str_eq(x0, x1) -> x0 = 1 if equal. Leaf.
str_eq:
1:  ldrb    w9, [x0], #1
    ldrb    w10, [x1], #1
    cmp     w9, w10
    b.ne    2f
    cbnz    w9, 1b
    mov     x0, #1
    ret
2:  mov     x0, #0
    ret

// trim(x0 = string) -> x0 = first non-space, x1 = length without trailing
// spaces. Leaf.
trim:
1:  ldrb    w9, [x0]
    cmp     w9, #' '
    b.ne    2f
    add     x0, x0, #1
    b       1b
2:  mov     x11, x0
3:  ldrb    w9, [x11]
    cbz     w9, 4f
    add     x11, x11, #1
    b       3b
4:  cmp     x11, x0
    b.eq    5f
    ldurb   w9, [x11, #-1]
    cmp     w9, #' '
    b.ne    5f
    sub     x11, x11, #1
    b       4b
5:  sub     x1, x11, x0
    ret

.section .rodata
.balign 8
C_INF_C: .quad 0x7FF0000000000000
commands:
    .quad c_help, cmd_help
    .quad c_exit, cmd_exit
    .quad c_quit, cmd_exit
    .quad c_q, cmd_exit
    .quad c_clear, cmd_clear
    .quad c_c, cmd_clear
    .quad c_ac, cmd_allclear
    .quad c_mc, cmd_mc
    .quad c_mr, cmd_mr
    .quad c_ms, cmd_ms
    .quad c_mplus, cmd_mplus
    .quad c_mminus, cmd_mminus
    .quad 0, 0

err_msgs:
    .quad e0, e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12
help_lines:
    .quad h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, 0

c_help:   .asciz "help"
c_exit:   .asciz "exit"
c_quit:   .asciz "quit"
c_q:      .asciz "q"
c_clear:  .asciz "clear"
c_c:      .asciz "c"
c_ac:     .asciz "ac"
c_mc:     .asciz "mc"
c_mr:     .asciz "mr"
c_ms:     .asciz "ms"
c_mplus:  .asciz "m+"
c_mminus: .asciz "m-"

e0:  .asciz "Error"
e1:  .asciz "Syntax error at character "
e2:  .asciz "Division by zero"
e3:  .asciz "Square root of a negative number"
e4:  .asciz "Result too large"
e5:  .asciz "Negative base needs whole exponent"
e6:  .asciz "Number out of range"
e7:  .asciz "Unknown word at character "
e8:  .asciz "Bracket mismatch at character "
e9:  .asciz "Too many nested brackets"
e10: .asciz "Result is not a number"
e11: .asciz "Incomplete expression"
e12: .asciz "No result yet"

h0:  .asciz "HELP"
h1:  .asciz ""
h2:  .asciz "Type an expression and press Enter."
h3:  .asciz "+ - * / and ^ (power), ( ) brackets"
h4:  .asciz "sqrt 2  sqrt(9)  pi  e  1.5e3"
h5:  .asciz "50+10% = 55  200*15% = 30  8% = 0.08"
h6:  .asciz "ans = last result; start a line with"
h7:  .asciz "+ * / ^ to go on from it: *2"
h8:  .asciz "Memory: ms store mr recall mc clear"
h9:  .asciz "m+ add  m- subtract  m = the memory"
h10: .asciz "Up: last input  Ctrl-U: clear line"
h11: .asciz "Backspace  Ctrl-L redraw  ? help"
h12: .asciz "clear (c), ac also clears memory"
h13: .asciz "exit (or q) stops the calculator"

s_contops:    .asciz "+*/^%"
s_ans:        .asciz "ans"
s_mr:         .asciz "mr"
s_eq:         .asciz "= "
s_eqsp:       .asciz " = "
s_mlabel:     .asciz "M = "
s_zero_disp:  .asciz "0"
s_empty:      .asciz ""
s_histlabel:  .asciz "History"
s_keys1:      .asciz "+ - * / ^ %  sqrt pi e  ans  ( )"
s_keys2:      .asciz "ms mr mc m+ m-  c  ? help  q exit"
s_title:      .ascii "INTENT TO SILICON   H616 ARM64 v"
.include "version.inc"
              .byte 0
s_bs:         .asciz "\b \b"
s_prompt:     .asciz "\r\x1b[K\x1b[1;32m> \x1b[0m"
s_endframe:   .asciz "\x1b[J"
s_clear_all:  .asciz "\x1b[0m\x1b[2J\x1b[H"
s_home:       .asciz "\x1b[H"
s_eol:        .asciz "\x1b[0m\x1b[K\n"
s_reset:      .asciz "\x1b[0m"
s_sty_border: .asciz "\x1b[36m"
s_sty_title:  .asciz "\x1b[1;37m"
s_sty_dim:    .asciz "\x1b[2m"
s_sty_result: .asciz "\x1b[1;33m"
s_sty_error:  .asciz "\x1b[1;31m"
s_sty_mem:    .asciz "\x1b[32m"
s_vert_l:     .asciz "\x1b[36m\xe2\x94\x82\x1b[0m "
s_vert_r:     .asciz " \x1b[36m\xe2\x94\x82\x1b[0m\x1b[K\n"
s_horiz:      .asciz "\xe2\x94\x80"
s_top:        .asciz "\xe2\x95\xad"
              .asciz "\xe2\x95\xae"
s_mid:        .asciz "\xe2\x94\x9c"
              .asciz "\xe2\x94\xa4"
s_bot:        .asciz "\xe2\x95\xb0"
              .asciz "\xe2\x95\xaf"
s_anykey:     .asciz "\x1b[K Press any key to return \x1b[J"
s_bye:        .asciz "\x1b[0m\x1b[2J\x1b[HCalculator closed.\n"

.section .bss
.balign 8
calc_ans:   .space 8
calc_mem:   .space 8
have_ans:   .space 8
inlen:      .space 8
last_cr:    .space 8
disp_kind:  .space 8
hist_count: .space 8
inbuf:      .space 64
last_line:  .space 64
exprbuf:    .space 80
disp_expr:  .space 64
disp_res:   .space 48
linebuf:    .space 96
history:    .space HIST_N * HIST_ESZ
