# calc.s - Intent to Silicon v0.2, RISC-V K230: layer 3, the calculator.
#
# A U-mode application with a text user interface drawn with ANSI escape
# sequences on the serial console. It reads keys through the kernel's read
# system call and draws through write; it has no other way to reach the
# hardware. Arithmetic is IEEE 754 double precision on the C908's FPU.
#
# Keys: printable characters edit the input line, Enter evaluates, Backspace
# deletes, Up recalls the last input, Ctrl-U clears the line, Ctrl-L redraws,
# ? shows help. Commands: help, clear (c), ac, ms, mr, mc, m+, m-, exit (q).

.include "calc.inc"

.equ INNER,    38                       # box width between the borders
.equ TEXTW,    36                       # text width (one space margin each side)
.equ MAXIN,    48                       # input line limit
.equ HIST_N,   8                        # history entries kept
.equ HIST_SHOW, 6                       # history lines shown
.equ HIST_ESZ, 64                       # bytes per entry: 40 expression + 24 result
.equ HIST_RES, 40

APP_HEADER _app_start, 1, "calculator"

.section .text
.global _app_start, calc_ans, calc_mem
_app_start:
    la      a0, s_clear_all
    call    u_puts
    call    draw_screen

main_loop:
    call    u_getc
    bltz    a0, main_loop
key:
    mv      s0, a0
    la      t0, last_cr                 # CR LF counts as one Enter
    ld      t1, 0(t0)
    sd      zero, 0(t0)
    li      t2, '\n'
    bne     s0, t2, 1f
    bnez    t1, main_loop
    j       k_enter
1:  li      t2, '\r'
    bne     s0, t2, 2f
    li      t1, 1
    sd      t1, 0(t0)
    j       k_enter
2:  li      t2, 0x7F
    beq     s0, t2, k_backspace
    li      t2, 0x08
    beq     s0, t2, k_backspace
    li      t2, 0x15                    # Ctrl-U
    beq     s0, t2, k_clearline
    li      t2, 0x03                    # Ctrl-C
    beq     s0, t2, k_clearline
    li      t2, 0x0C                    # Ctrl-L
    beq     s0, t2, k_redraw
    li      t2, 0x1B
    beq     s0, t2, k_escape
    li      t2, '?'
    beq     s0, t2, k_help
    li      t2, 0x20
    bltu    s0, t2, main_loop           # other control keys: ignored
    li      t2, 0x7E
    bgtu    s0, t2, main_loop
    # printable: append (lower case) and echo
    la      t0, inlen
    ld      t1, 0(t0)
    li      t2, MAXIN
    bltu    t1, t2, 3f
    li      a0, 0x07                    # line full: bell
    call    u_putraw
    j       main_loop
3:  addi    t3, s0, -'A'
    li      t4, 26
    bgeu    t3, t4, 4f
    addi    s0, s0, 'a' - 'A'
4:  la      t2, inbuf
    add     t2, t2, t1
    sb      s0, 0(t2)
    sb      zero, 1(t2)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    mv      a0, s0
    call    u_putraw
    j       main_loop

k_backspace:
    la      t0, inlen
    ld      t1, 0(t0)
    beqz    t1, main_loop
    addi    t1, t1, -1
    sd      t1, 0(t0)
    la      t2, inbuf
    add     t2, t2, t1
    sb      zero, 0(t2)
    la      a0, s_bs
    call    u_puts
    j       main_loop

k_clearline:
    la      t0, inlen
    sd      zero, 0(t0)
    la      t0, inbuf
    sb      zero, 0(t0)
    call    draw_prompt
    j       main_loop

k_redraw:
    la      a0, s_clear_all
    call    u_puts
    call    draw_screen
    j       main_loop

k_help:
    call    show_help
    j       main_loop

# Escape: ESC [ A (Up) recalls the last input, ESC [ B (Down) clears the
# line, other sequences are ignored. ESC then any other key clears the line
# and that key is handled normally.
k_escape:
    call    u_getc
    li      t0, '['
    beq     a0, t0, 1f
    li      t0, 'O'
    beq     a0, t0, 1f
    mv      s1, a0
    la      t0, inlen
    sd      zero, 0(t0)
    la      t0, inbuf
    sb      zero, 0(t0)
    call    draw_prompt
    mv      a0, s1
    j       key
1:  call    u_getc                      # parameters, then the final byte
    li      t0, 0x40
    bltu    a0, t0, 1b
    li      t0, 'A'
    beq     a0, t0, 2f
    li      t0, 'B'
    beq     a0, t0, k_clearline
    j       main_loop
2:  la      a0, inbuf                   # Up: recall the last input
    la      a1, last_line
    li      a2, MAXIN
    call    str_copy
    la      t0, inlen
    sd      a0, 0(t0)
    call    draw_prompt
    j       main_loop

# ---------------------------------------------------------------- Enter
k_enter:
    la      a0, inbuf                   # trim spaces at both ends
    call    trim
    mv      s1, a0                      # s1 = start, s2 = length
    mv      s2, a1
    beqz    s2, done_line
    add     t0, s1, s2
    sb      zero, 0(t0)
    la      a0, last_line
    mv      a1, s1
    li      a2, MAXIN
    call    str_copy
    # commands
    la      s3, commands
1:  ld      a1, 0(s3)
    beqz    a1, expression
    mv      a0, s1
    call    str_eq
    bnez    a0, 2f
    addi    s3, s3, 16
    j       1b
2:  ld      t0, 8(s3)
    jalr    t0
    j       done_line

expression:
    # Starting with an operator continues from the last result.
    la      a0, exprbuf
    lbu     t0, 0(s1)
    la      t1, s_contops
3:  lbu     t2, 0(t1)
    beqz    t2, 5f
    beq     t0, t2, 4f
    addi    t1, t1, 1
    j       3b
4:  la      t3, have_ans
    ld      t3, 0(t3)
    beqz    t3, 5f
    la      a1, s_ans
    li      a2, 8
    call    str_copy
    la      a0, exprbuf
    addi    a0, a0, 3
5:  mv      a1, s1
    li      a2, MAXIN
    call    str_copy
    la      a0, disp_expr
    la      a1, exprbuf
    li      a2, 63
    call    str_copy
    la      a0, exprbuf
    call    eval
    bnez    a0, 6f
    la      t0, calc_ans
    fsd     fa0, 0(t0)
    la      t0, have_ans
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, disp_res
    call    fmt_double
    la      t0, disp_kind
    li      t1, 1
    sd      t1, 0(t0)
    call    hist_push
    j       done_line
6:  call    set_error
done_line:
    la      t0, inlen
    sd      zero, 0(t0)
    la      t0, inbuf
    sb      zero, 0(t0)
    call    draw_screen
    j       main_loop

# set_error(a0 = code, a1 = position): error text into disp_res
set_error:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    mv      s1, a1
    la      t0, disp_kind
    li      t1, 2
    sd      t1, 0(t0)
    li      t0, E_COUNT
    bltu    s0, t0, 1f
    li      s0, E_SYNTAX
1:  la      t0, err_msgs
    slli    t1, s0, 3
    add     t0, t0, t1
    ld      a1, 0(t0)
    la      a0, disp_res
    li      a2, 40
    call    str_copy                    # a0 = length
    li      t0, E_SYNTAX                # these three say where
    beq     s0, t0, 2f
    li      t0, E_NAME
    beq     s0, t0, 2f
    li      t0, E_PAREN
    beq     s0, t0, 2f
    j       3f
2:  la      t0, disp_res
    add     a2, t0, a0
    mv      a0, s1
    li      a1, 1
    call    put_digits_at
    sb      zero, 0(a0)
3:  ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# put_digits_at(a0 = value, a2 = out) -> a0 = end (no NUL)
put_digits_at:
    li      t1, 10
    li      t2, 1                       # divisor
1:  mul     t3, t2, t1
    bgtu    t3, a0, 2f
    mv      t2, t3
    j       1b
2:  divu    t3, a0, t2
    remu    a0, a0, t2
    addi    t3, t3, '0'
    sb      t3, 0(a2)
    addi    a2, a2, 1
    divu    t2, t2, t1
    bnez    t2, 2b
    mv      a0, a2
    ret

# hist_push(): add disp_expr = disp_res to the history ring
hist_push:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    la      t0, hist_count
    ld      t1, 0(t0)
    andi    t2, t1, HIST_N - 1
    addi    t1, t1, 1
    sd      t1, 0(t0)
    slli    t2, t2, 6
    la      s0, history
    add     s0, s0, t2
    mv      a0, s0
    la      a1, disp_expr
    li      a2, HIST_RES - 1
    call    str_copy
    addi    a0, s0, HIST_RES
    la      a1, disp_res
    li      a2, HIST_ESZ - HIST_RES - 1
    call    str_copy
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# ---------------------------------------------------------------- commands
cmd_help:
    j       show_help

cmd_exit:
    la      a0, s_bye
    call    u_puts
    li      a0, 0
    call    u_exit

cmd_allclear:
    la      t0, calc_mem
    sd      zero, 0(t0)
cmd_clear:
    la      t0, hist_count
    sd      zero, 0(t0)
    la      t0, disp_kind
    sd      zero, 0(t0)
    la      t0, have_ans
    sd      zero, 0(t0)
    la      t0, calc_ans
    sd      zero, 0(t0)
    la      t0, disp_expr
    sb      zero, 0(t0)
    ret

cmd_mc:
    la      t0, calc_mem
    sd      zero, 0(t0)
    ret

cmd_mr:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    la      t0, calc_mem
    fld     fa0, 0(t0)
    la      t0, calc_ans
    fsd     fa0, 0(t0)
    la      t0, have_ans
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, disp_res
    call    fmt_double
    la      t0, disp_kind
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, disp_expr
    la      a1, s_mr
    li      a2, 8
    call    str_copy
    ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

cmd_ms:
    li      a0, 0
    j       mem_op
cmd_mplus:
    li      a0, 1
    j       mem_op
cmd_mminus:
    li      a0, 2
# mem_op(a0 = 0 store, 1 add, 2 subtract) using the last result
mem_op:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    la      t0, have_ans
    ld      t0, 0(t0)
    bnez    t0, 1f
    li      a0, E_COUNT                 # "No result yet"
    li      a1, 0
    call    set_error
    j       9f
1:  la      t0, calc_ans
    fld     ft0, 0(t0)
    la      t1, calc_mem
    fld     ft1, 0(t1)
    beqz    a0, 2f
    li      t2, 1
    beq     a0, t2, 3f
    fsub.d  ft0, ft1, ft0
    j       2f
3:  fadd.d  ft0, ft1, ft0
2:  fclass.d t2, ft0
    andi    t2, t2, 0x381
    beqz    t2, 4f
    li      a0, E_OVERFLOW
    li      a1, 0
    call    set_error
    j       9f
4:  fsd     ft0, 0(t1)
9:  ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# ---------------------------------------------------------------- drawing
# draw_screen(): the whole calculator, then the prompt.
draw_screen:
    addi    sp, sp, -64
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    sd      s2, 24(sp)
    la      a0, s_home
    call    u_puts
    la      a0, s_top
    call    hline
    la      a0, s_title
    li      a1, 0
    la      a2, s_sty_title
    call    box_text
    la      a0, s_mid
    call    hline
    # status line: memory
    la      t0, calc_mem
    ld      t1, 0(t0)
    slli    t1, t1, 1                   # +0 and -0 both count as empty
    beqz    t1, 1f
    la      a0, linebuf
    la      a1, s_mlabel
    li      a2, 8
    call    str_copy
    la      t0, calc_mem
    fld     fa0, 0(t0)
    la      a0, linebuf
    addi    a0, a0, 4
    call    fmt_double
    la      a0, linebuf
    li      a1, 0
    la      a2, s_sty_mem
    call    box_text
    j       2f
1:  la      a0, s_empty
    li      a1, 0
    li      a2, 0
    call    box_text
2:  # expression line
    la      a0, disp_expr
    li      a1, 1
    la      a2, s_sty_dim
    call    box_text
    # result line
    la      t0, disp_kind
    ld      t0, 0(t0)
    li      t1, 1
    beq     t0, t1, 3f
    li      t1, 2
    beq     t0, t1, 4f
    la      a0, s_zero_disp
    li      a1, 1
    la      a2, s_sty_result
    call    box_text
    j       5f
3:  la      a0, linebuf
    la      a1, s_eq
    li      a2, 4
    call    str_copy
    la      a0, linebuf
    addi    a0, a0, 2
    la      a1, disp_res
    li      a2, 40
    call    str_copy
    la      a0, linebuf
    li      a1, 1
    la      a2, s_sty_result
    call    box_text
    j       5f
4:  la      a0, disp_res
    li      a1, 1
    la      a2, s_sty_error
    call    box_text
5:  la      a0, s_mid
    call    hline
    la      a0, s_histlabel
    li      a1, 0
    la      a2, s_sty_dim
    call    box_text
    # history, newest first
    la      t0, hist_count
    ld      s0, 0(t0)                   # entries pushed
    li      s1, 0                       # line number
6:  li      t0, HIST_SHOW
    bgeu    s1, t0, 9f
    li      t0, HIST_N
    bgeu    s1, t0, 8f
    bgeu    s1, s0, 8f
    sub     t1, s0, s1
    addi    t1, t1, -1
    andi    t1, t1, HIST_N - 1
    slli    t1, t1, 6
    la      s2, history
    add     s2, s2, t1
    la      a0, linebuf
    mv      a1, s2
    li      a2, HIST_RES
    call    str_copy
    la      t0, linebuf
    add     a0, t0, a0
    la      a1, s_eqsp
    li      a2, 4
    call    str_copy_at
    addi    a1, s2, HIST_RES
    li      a2, 24
    call    str_copy_at
    la      a0, linebuf
    li      a1, 0
    li      a2, 0
    call    box_text
    j       7f
8:  la      a0, s_empty
    li      a1, 0
    li      a2, 0
    call    box_text
7:  addi    s1, s1, 1
    j       6b
9:  la      a0, s_mid
    call    hline
    la      a0, s_keys1
    li      a1, 0
    la      a2, s_sty_dim
    call    box_text
    la      a0, s_keys2
    li      a1, 0
    la      a2, s_sty_dim
    call    box_text
    la      a0, s_bot
    call    hline
    call    draw_prompt
    la      a0, s_endframe
    call    u_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    ld      s2, 24(sp)
    addi    sp, sp, 64
    ret

# draw_prompt(): rewrite the input line in place
draw_prompt:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    la      a0, s_prompt
    call    u_puts
    la      a0, inbuf
    call    u_puts
    ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# hline(a0 = 3-part spec: left corner, right corner as two NUL strings)
hline:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    la      a0, s_sty_border
    call    u_puts
    mv      a0, s0
    call    u_puts
    li      s1, INNER
1:  la      a0, s_horiz
    call    u_puts
    addi    s1, s1, -1
    bnez    s1, 1b
2:  lbu     t0, 0(s0)                   # skip to the right corner string
    addi    s0, s0, 1
    bnez    t0, 2b
    mv      a0, s0
    call    u_puts
    la      a0, s_eol
    call    u_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# box_text(a0 = ASCII text, a1 = 0 left / 1 right aligned, a2 = style or 0)
# One boxed line, TEXTW columns of text; longer text is cut with < or >.
box_text:
    addi    sp, sp, -48
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    sd      s2, 24(sp)
    sd      s3, 32(sp)
    sd      s4, 40(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    call    str_len
    mv      s3, a0                      # length
    li      s4, 0                       # cut marker: 0 none, '<' or '>'
    li      t0, TEXTW
    bleu    s3, t0, 1f
    li      t1, TEXTW - 1
    beqz    s1, 2f
    sub     t2, s3, t1                  # right aligned: keep the end
    add     s0, s0, t2
    li      s4, '<'
    mv      s3, t1
    j       1f
2:  li      s4, '>'
    mv      s3, t1
1:  la      a0, s_vert_l
    call    u_puts
    li      t0, TEXTW                   # padding before right-aligned text
    sub     t0, t0, s3
    beqz    s4, 3f
    addi    t0, t0, -1
3:  beqz    s1, 4f
    mv      a0, t0
    call    spaces
4:  beqz    s2, 5f
    mv      a0, s2
    call    u_puts
5:  li      t0, '<'
    bne     s4, t0, 6f
    mv      a0, s4
    call    u_putraw
6:  mv      a0, s3                      # the text itself
    mv      a1, s0
    call    put_n
    li      t0, '>'
    bne     s4, t0, 7f
    mv      a0, s4
    call    u_putraw
7:  beqz    s2, 8f
    la      a0, s_reset
    call    u_puts
8:  bnez    s1, 9f
    li      t0, TEXTW
    sub     a0, t0, s3
    beqz    s4, 10f
    addi    a0, a0, -1
10: call    spaces
9:  la      a0, s_vert_r
    call    u_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    ld      s2, 24(sp)
    ld      s3, 32(sp)
    ld      s4, 40(sp)
    addi    sp, sp, 48
    ret

# spaces(a0 = count)
spaces:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    mv      s0, a0
1:  blez    s0, 2f
    li      a0, ' '
    call    u_putraw
    addi    s0, s0, -1
    j       1b
2:  ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# put_n(a0 = count, a1 = text)
put_n:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    mv      s1, a1
1:  beqz    s0, 2f
    lbu     a0, 0(s1)
    call    u_putraw
    addi    s1, s1, 1
    addi    s0, s0, -1
    j       1b
2:  ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# show_help(): help panel; any key returns
show_help:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    la      a0, s_clear_all
    call    u_puts
    la      a0, s_top
    call    hline
    la      s0, help_lines
1:  ld      a0, 0(s0)
    beqz    a0, 2f
    li      a1, 0
    li      a2, 0
    call    box_text
    addi    s0, s0, 8
    j       1b
2:  la      a0, s_bot
    call    hline
    la      a0, s_anykey
    call    u_puts
    call    u_getc
    la      a0, s_clear_all
    call    u_puts
    call    draw_screen
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# ---------------------------------------------------------------- strings
# str_len(a0) -> a0
str_len:
    mv      t0, a0
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     a0, t0, a0
    ret

# str_copy(a0 = dst, a1 = src, a2 = max chars) -> a0 = chars copied; NUL ends dst
str_copy:
    li      t0, 0
1:  bgeu    t0, a2, 2f
    add     t1, a1, t0
    lbu     t1, 0(t1)
    beqz    t1, 2f
    add     t2, a0, t0
    sb      t1, 0(t2)
    addi    t0, t0, 1
    j       1b
2:  add     t2, a0, t0
    sb      zero, 0(t2)
    mv      a0, t0
    ret

# str_copy_at(a0 = dst, a1 = src, a2 = max) -> a0 = new end (NUL written)
str_copy_at:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    mv      s0, a0
    call    str_copy
    add     a0, s0, a0
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# str_eq(a0, a1) -> a0 = 1 if equal
str_eq:
1:  lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, 2f
    beqz    t0, 3f
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  li      a0, 0
    ret
3:  li      a0, 1
    ret

# trim(a0 = string) -> a0 = first non-space, a1 = length without trailing spaces
trim:
1:  lbu     t0, 0(a0)
    li      t1, ' '
    bne     t0, t1, 2f
    addi    a0, a0, 1
    j       1b
2:  mv      t2, a0
3:  lbu     t0, 0(t2)
    beqz    t0, 4f
    addi    t2, t2, 1
    j       3b
4:  beq     t2, a0, 5f
    lbu     t0, -1(t2)
    li      t1, ' '
    bne     t0, t1, 5f
    addi    t2, t2, -1
    j       4b
5:  sub     a1, t2, a0
    ret

.section .rodata
.balign 8
commands:
    .dword c_help, cmd_help
    .dword c_exit, cmd_exit
    .dword c_quit, cmd_exit
    .dword c_q, cmd_exit
    .dword c_clear, cmd_clear
    .dword c_c, cmd_clear
    .dword c_ac, cmd_allclear
    .dword c_mc, cmd_mc
    .dword c_mr, cmd_mr
    .dword c_ms, cmd_ms
    .dword c_mplus, cmd_mplus
    .dword c_mminus, cmd_mminus
    .dword 0, 0

err_msgs:
    .dword e0, e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, e12
help_lines:
    .dword h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, 0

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
h5:   .asciz "50+10% = 55  200*15% = 30  8% = 0.08"
h6:  .asciz "ans = last result; start a line with"
h7:  .asciz "+ * / ^ to go on from it: *2"
h8:   .asciz "Memory: ms store mr recall mc clear"
h9:   .asciz "m+ add  m- subtract  m = the memory"
h10:  .asciz "Up: last input  Ctrl-U: clear line"
h11:  .asciz "Backspace  Ctrl-L redraw  ? help"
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
s_title:      .ascii "INTENT TO SILICON   RISC-V K230 v"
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
