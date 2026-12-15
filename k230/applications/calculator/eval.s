# eval.s - expression evaluator (recursive descent, double precision).
#
#   expr    := term (('+' | '-') term)*
#   term    := unary (('*' | 'x' | '/') unary)*
#   unary   := ('-' | '+') unary | power
#   power   := postfix ('^' unary)?            right associative: 2^3^2 = 2^9
#   postfix := primary '%'*                    x% = x / 100
#   primary := number | '(' expr ')' | 'sqrt' primary | 'pi' | 'e' | 'ans' | 'm'
#
# Percent follows the usual calculator rule: in a + b% and a - b% the b% is
# taken of a (50+10% = 55); elsewhere b% is b/100 (200*15% = 30).
# Errors unwind straight back to eval through calc_raise.

.include "calc.inc"

.section .text
.global eval, calc_raise

# eval(a0 = NUL-terminated lower-case text)
#   -> a0 = 0 and fa0 = value, or a0 = error code and a1 = 1-based position
eval:
    addi    sp, sp, -96
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    sd      s2, 24(sp)
    sd      s3, 32(sp)
    fsd     fs0, 40(sp)
    fsd     fs1, 48(sp)
    fsd     fs2, 56(sp)
    la      t0, eval_sp
    sd      sp, 0(t0)
    la      t0, eval_base
    sd      a0, 0(t0)
    la      t0, eval_depth
    sd      zero, 0(t0)
    mv      s1, a0
    call    skip_ws
    lbu     t0, 0(s1)
    bnez    t0, 1f
    li      a0, E_INCOMPLETE
    j       calc_raise
1:  call    parse_expr
    call    skip_ws
    lbu     t0, 0(s1)
    beqz    t0, 2f
    li      a0, E_SYNTAX                # something left over
    li      t1, ')'
    bne     t0, t1, calc_raise
    li      a0, E_PAREN                 # a ')' without its '('
    j       calc_raise
2:  call    check_value
    li      a0, 0
    li      a1, 0
eval_out:
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    ld      s2, 24(sp)
    ld      s3, 32(sp)
    fld     fs0, 40(sp)
    fld     fs1, 48(sp)
    fld     fs2, 56(sp)
    addi    sp, sp, 96
    ret

# calc_raise(a0 = error code): abandon the evaluation, return from eval.
calc_raise:
    la      t0, eval_base
    ld      t0, 0(t0)
    sub     a1, s1, t0
    addi    a1, a1, 1
    la      t0, eval_sp
    ld      sp, 0(t0)
    j       eval_out

# check_value(fa0): raise on inf or NaN
check_value:
    fclass.d t0, fa0
    andi    t1, t0, 0x81
    beqz    t1, 1f
    li      a0, E_OVERFLOW
    j       calc_raise
1:  andi    t1, t0, 0x300
    beqz    t1, 2f
    li      a0, E_NAN
    j       calc_raise
2:  ret

skip_ws:
1:  lbu     t0, 0(s1)
    li      t1, ' '
    bne     t0, t1, 2f
    addi    s1, s1, 1
    j       1b
2:  ret

# parse_expr -> fa0, a0 = 1 if the whole expression was a single percent term
parse_expr:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    fsd     fs0, 8(sp)
    sd      s2, 16(sp)
    sd      s3, 24(sp)
    la      t0, eval_depth
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    li      t2, MAX_DEPTH
    ble     t1, t2, 1f
    li      a0, E_DEPTH
    j       calc_raise
1:  call    parse_term
    fmv.d   fs0, fa0
    mv      s3, a0                      # percent flag of a lone first term
2:  call    skip_ws
    lbu     s2, 0(s1)
    li      t0, '+'
    beq     s2, t0, 3f
    li      t0, '-'
    beq     s2, t0, 3f
    fmv.d   fa0, fs0
    mv      a0, s3
    la      t0, eval_depth
    ld      t1, 0(t0)
    addi    t1, t1, -1
    sd      t1, 0(t0)
    ld      ra, 0(sp)
    fld     fs0, 8(sp)
    ld      s2, 16(sp)
    ld      s3, 24(sp)
    addi    sp, sp, 32
    ret
3:  addi    s1, s1, 1
    call    parse_term
    beqz    a0, 4f
    fmul.d  fa0, fs0, fa0               # a + b%: b percent of a
4:  li      t0, '+'
    bne     s2, t0, 5f
    fadd.d  fs0, fs0, fa0
    j       6f
5:  fsub.d  fs0, fs0, fa0
6:  fmv.d   fa0, fs0
    call    check_value
    li      s3, 0
    j       2b

# parse_term -> fa0, a0 = percent flag of a lone factor
parse_term:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    fsd     fs0, 8(sp)
    sd      s2, 16(sp)
    sd      s3, 24(sp)
    call    parse_unary
    fmv.d   fs0, fa0
    mv      s3, a0
1:  call    skip_ws
    lbu     s2, 0(s1)
    li      t0, '*'
    beq     s2, t0, 2f
    li      t0, 'x'
    beq     s2, t0, 2f
    li      t0, '/'
    beq     s2, t0, 2f
    fmv.d   fa0, fs0
    mv      a0, s3
    ld      ra, 0(sp)
    fld     fs0, 8(sp)
    ld      s2, 16(sp)
    ld      s3, 24(sp)
    addi    sp, sp, 32
    ret
2:  addi    s1, s1, 1
    call    parse_unary
    li      s3, 0
    li      t0, '/'
    beq     s2, t0, 3f
    fmul.d  fs0, fs0, fa0
    j       4f
3:  fmv.d.x ft0, zero
    feq.d   t1, fa0, ft0
    beqz    t1, 5f
    li      a0, E_DIV0
    j       calc_raise
5:  fdiv.d  fs0, fs0, fa0
4:  fmv.d   fa0, fs0
    call    check_value
    j       1b

# parse_unary -> fa0, a0 = percent flag
parse_unary:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    call    skip_ws
    lbu     t0, 0(s1)
    li      t1, '-'
    beq     t0, t1, 1f
    li      t1, '+'
    beq     t0, t1, 2f
    call    parse_power
    j       3f
1:  addi    s1, s1, 1
    call    parse_unary
    fneg.d  fa0, fa0
    j       3f
2:  addi    s1, s1, 1
    call    parse_unary
3:  ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# parse_power -> fa0, a0 = percent flag
parse_power:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    fsd     fs0, 8(sp)
    sd      s2, 16(sp)
    call    parse_postfix
    mv      s2, a0
    call    skip_ws
    lbu     t0, 0(s1)
    li      t1, '^'
    bne     t0, t1, 1f
    addi    s1, s1, 1
    fmv.d   fs0, fa0
    call    parse_unary
    fmv.d   fa1, fa0
    fmv.d   fa0, fs0
    call    fpow
    li      s2, 0
1:  mv      a0, s2
    ld      ra, 0(sp)
    fld     fs0, 8(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 32
    ret

# parse_postfix -> fa0, a0 = 1 if a '%' was applied
parse_postfix:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s2, 8(sp)
    call    parse_primary
    li      s2, 0
1:  call    skip_ws
    lbu     t0, 0(s1)
    li      t1, '%'
    bne     t0, t1, 2f
    addi    s1, s1, 1
    fld     ft0, C_HUNDRED, t0
    fdiv.d  fa0, fa0, ft0
    li      s2, 1
    j       1b
2:  mv      a0, s2
    ld      ra, 0(sp)
    ld      s2, 8(sp)
    addi    sp, sp, 32
    ret

# parse_primary -> fa0
parse_primary:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s2, 8(sp)
    call    skip_ws
    lbu     t0, 0(s1)
    beqz    t0, p_incomplete
    li      t1, '.'
    beq     t0, t1, p_number
    addi    t1, t0, -'0'
    li      t2, 10
    bltu    t1, t2, p_number
    li      t1, '('
    beq     t0, t1, p_paren
    addi    t1, t0, -'a'
    li      t2, 26
    bltu    t1, t2, p_word
    li      a0, E_SYNTAX
    j       calc_raise
p_incomplete:
    li      a0, E_INCOMPLETE
    j       calc_raise
p_number:
    call    parse_number
    j       p_done
p_paren:
    addi    s1, s1, 1
    call    parse_expr
    call    skip_ws
    lbu     t0, 0(s1)
    li      t1, ')'
    beq     t0, t1, 1f
    li      a0, E_PAREN
    j       calc_raise
1:  addi    s1, s1, 1
    j       p_done
p_word:                                 # s2 = start, s1 = after the word
    mv      s2, s1
1:  lbu     t0, 0(s1)
    addi    t1, t0, -'a'
    li      t2, 26
    bgeu    t1, t2, 2f
    addi    s1, s1, 1
    j       1b
2:  sub     t3, s1, s2                  # length
    la      t4, words
3:  lbu     t5, 0(t4)                   # entry: length, name, handler index
    beqz    t5, p_unknown
    bne     t5, t3, 5f
    li      t6, 0
4:  add     a2, s2, t6
    lbu     a2, 0(a2)
    add     a3, t4, t6
    lbu     a3, 1(a3)
    bne     a2, a3, 5f
    addi    t6, t6, 1
    bltu    t6, t3, 4b
    add     a3, t4, t3
    lbu     a3, 1(a3)                   # handler index
    j       p_word_found
5:  add     t4, t4, t5
    addi    t4, t4, 2
    j       3b
p_unknown:
    mv      s1, s2
    li      a0, E_NAME
    j       calc_raise
p_word_found:
    li      t0, 1
    beq     a3, t0, w_sqrt
    li      t0, 2
    beq     a3, t0, w_pi
    li      t0, 3
    beq     a3, t0, w_e
    li      t0, 4
    beq     a3, t0, w_ans
w_mem:
    la      t0, calc_mem
    fld     fa0, 0(t0)
    j       p_done
w_pi:
    fld     fa0, C_PI, t0
    j       p_done
w_e:
    fld     fa0, C_E, t0
    j       p_done
w_ans:
    la      t0, calc_ans
    fld     fa0, 0(t0)
    j       p_done
w_sqrt:
    call    parse_postfix
    fmv.d.x ft0, zero
    flt.d   t1, fa0, ft0
    beqz    t1, 1f
    li      a0, E_SQRT
    j       calc_raise
1:  fsqrt.d fa0, fa0
p_done:
    ld      ra, 0(sp)
    ld      s2, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
# length, name, handler (1 sqrt, 2 pi, 3 e, 4 ans, 5 memory); 0 ends the list
words:
    .byte 4
    .ascii "sqrt"
    .byte 1
    .byte 2
    .ascii "pi"
    .byte 2
    .byte 1
    .ascii "e"
    .byte 3
    .byte 3
    .ascii "ans"
    .byte 4
    .byte 1
    .ascii "m"
    .byte 5
    .byte 0

.section .bss
.balign 8
eval_sp:    .space 8
eval_base:  .space 8
eval_depth: .space 8
