// eval.s - expression evaluator (recursive descent, double precision),
// AArch64 port of the K230 version with the same grammar and rules.
//
//   expr    := term (('+' | '-') term)*
//   term    := unary (('*' | 'x' | '/') unary)*
//   unary   := ('-' | '+') unary | power
//   power   := postfix ('^' unary)?            right associative: 2^3^2 = 2^9
//   postfix := primary '%'*                    x% = x / 100
//   primary := number | '(' expr ')' | 'sqrt' primary | 'pi' | 'e' | 'ans' | 'm'
//
// Percent follows the usual calculator rule: in a + b% and a - b% the b% is
// taken of a (50+10% = 55); elsewhere b% is b/100 (200*15% = 30).
// Errors unwind straight back to eval through calc_raise.
// x20 is the text pointer throughout; eval saves every callee-saved
// register the evaluator uses (x19-x22, d8-d10), so calc_raise only has to
// reset the stack pointer.

.include "calc.inc"

.section .text
.global eval, calc_raise

// eval(x0 = NUL-terminated lower-case text)
//   -> x0 = 0 and d0 = value, or x0 = error code and x1 = 1-based position
eval:
    stp     x29, x30, [sp, #-80]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     d8, d9, [sp, #48]
    str     d10, [sp, #64]
    adrp    x9, eval_sp
    add     x9, x9, :lo12:eval_sp
    mov     x10, sp
    str     x10, [x9]                   // eval_sp
    str     x0, [x9, #8]                // eval_base
    str     xzr, [x9, #16]              // eval_depth
    mov     x20, x0
    bl      skip_ws
    ldrb    w9, [x20]
    cbnz    w9, 1f
    mov     x0, #E_INCOMPLETE
    b       calc_raise
1:  bl      parse_expr
    bl      skip_ws
    ldrb    w9, [x20]
    cbz     w9, 2f
    mov     x0, #E_SYNTAX               // something left over
    cmp     w9, #')'
    b.ne    calc_raise
    mov     x0, #E_PAREN                // a ')' without its '('
    b       calc_raise
2:  bl      check_value
    mov     x0, #0
    mov     x1, #0
eval_out:
    ldr     d10, [sp, #64]
    ldp     d8, d9, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret

// calc_raise(x0 = error code): abandon the evaluation, return from eval.
calc_raise:
    adrp    x9, eval_sp
    add     x9, x9, :lo12:eval_sp
    ldr     x10, [x9, #8]
    sub     x1, x20, x10
    add     x1, x1, #1
    ldr     x10, [x9]
    mov     sp, x10
    b       eval_out

// check_value(d0): raise on inf or NaN
check_value:
    fcmp    d0, d0
    b.vs    2f
    fabs    d16, d0
    ldr     d17, C_INF_E
    fcmp    d16, d17
    b.ne    1f
    mov     x0, #E_OVERFLOW
    b       calc_raise
1:  ret
2:  mov     x0, #E_NAN
    b       calc_raise

skip_ws:
1:  ldrb    w9, [x20]
    cmp     w9, #' '
    b.ne    2f
    add     x20, x20, #1
    b       1b
2:  ret

// parse_expr -> d0, x0 = 1 if the whole expression was a single percent term
parse_expr:
    stp     x29, x30, [sp, #-48]!
    str     d8, [sp, #16]
    stp     x21, x22, [sp, #32]
    adrp    x9, eval_depth
    add     x9, x9, :lo12:eval_depth
    ldr     x10, [x9]
    add     x10, x10, #1
    str     x10, [x9]
    cmp     x10, #MAX_DEPTH
    b.le    1f
    mov     x0, #E_DEPTH
    b       calc_raise
1:  bl      parse_term
    fmov    d8, d0
    mov     x22, x0                     // percent flag of a lone first term
2:  bl      skip_ws
    ldrb    w21, [x20]
    cmp     w21, #'+'
    b.eq    3f
    cmp     w21, #'-'
    b.eq    3f
    fmov    d0, d8
    mov     x0, x22
    adrp    x9, eval_depth
    add     x9, x9, :lo12:eval_depth
    ldr     x10, [x9]
    sub     x10, x10, #1
    str     x10, [x9]
    ldp     x21, x22, [sp, #32]
    ldr     d8, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret
3:  add     x20, x20, #1
    bl      parse_term
    cbz     x0, 4f
    fmul    d0, d8, d0                  // a + b%: b percent of a
4:  cmp     w21, #'+'
    b.ne    5f
    fadd    d8, d8, d0
    b       6f
5:  fsub    d8, d8, d0
6:  fmov    d0, d8
    bl      check_value
    mov     x22, #0
    b       2b

// parse_term -> d0, x0 = percent flag of a lone factor
parse_term:
    stp     x29, x30, [sp, #-48]!
    str     d8, [sp, #16]
    stp     x21, x22, [sp, #32]
    bl      parse_unary
    fmov    d8, d0
    mov     x22, x0
1:  bl      skip_ws
    ldrb    w21, [x20]
    cmp     w21, #'*'
    b.eq    2f
    cmp     w21, #'x'
    b.eq    2f
    cmp     w21, #'/'
    b.eq    2f
    fmov    d0, d8
    mov     x0, x22
    ldp     x21, x22, [sp, #32]
    ldr     d8, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret
2:  add     x20, x20, #1
    bl      parse_unary
    mov     x22, #0
    cmp     w21, #'/'
    b.eq    3f
    fmul    d8, d8, d0
    b       4f
3:  fcmp    d0, #0.0
    b.ne    5f
    mov     x0, #E_DIV0
    b       calc_raise
5:  fdiv    d8, d8, d0
4:  fmov    d0, d8
    bl      check_value
    b       1b

// parse_unary -> d0, x0 = percent flag
parse_unary:
    stp     x29, x30, [sp, #-16]!
    bl      skip_ws
    ldrb    w9, [x20]
    cmp     w9, #'-'
    b.eq    1f
    cmp     w9, #'+'
    b.eq    2f
    bl      parse_power
    b       3f
1:  add     x20, x20, #1
    bl      parse_unary
    fneg    d0, d0
    b       3f
2:  add     x20, x20, #1
    bl      parse_unary
3:  ldp     x29, x30, [sp], #16
    ret

// parse_power -> d0, x0 = percent flag
parse_power:
    stp     x29, x30, [sp, #-32]!
    str     d8, [sp, #16]
    str     x21, [sp, #24]
    bl      parse_postfix
    mov     x21, x0
    bl      skip_ws
    ldrb    w9, [x20]
    cmp     w9, #'^'
    b.ne    1f
    add     x20, x20, #1
    fmov    d8, d0
    bl      parse_unary
    fmov    d1, d0
    fmov    d0, d8
    bl      fpow
    mov     x21, #0
1:  mov     x0, x21
    ldr     x21, [sp, #24]
    ldr     d8, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// parse_postfix -> d0, x0 = 1 if a '%' was applied
parse_postfix:
    stp     x29, x30, [sp, #-32]!
    str     x21, [sp, #16]
    bl      parse_primary
    mov     x21, #0
1:  bl      skip_ws
    ldrb    w9, [x20]
    cmp     w9, #'%'
    b.ne    2f
    add     x20, x20, #1
    ldr     d16, C_HUNDRED
    fdiv    d0, d0, d16
    mov     x21, #1
    b       1b
2:  mov     x0, x21
    ldr     x21, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// parse_primary -> d0
parse_primary:
    stp     x29, x30, [sp, #-32]!
    str     x21, [sp, #16]
    bl      skip_ws
    ldrb    w9, [x20]
    cbz     w9, p_incomplete
    cmp     w9, #'.'
    b.eq    p_number
    sub     w10, w9, #'0'
    cmp     w10, #10
    b.lo    p_number
    cmp     w9, #'('
    b.eq    p_paren
    sub     w10, w9, #'a'
    cmp     w10, #26
    b.lo    p_word
    mov     x0, #E_SYNTAX
    b       calc_raise
p_incomplete:
    mov     x0, #E_INCOMPLETE
    b       calc_raise
p_number:
    bl      parse_number
    b       p_done
p_paren:
    add     x20, x20, #1
    bl      parse_expr
    bl      skip_ws
    ldrb    w9, [x20]
    cmp     w9, #')'
    b.eq    1f
    mov     x0, #E_PAREN
    b       calc_raise
1:  add     x20, x20, #1
    b       p_done
p_word:                                 // x21 = start, x20 = after the word
    mov     x21, x20
1:  ldrb    w9, [x20]
    sub     w10, w9, #'a'
    cmp     w10, #26
    b.hs    2f
    add     x20, x20, #1
    b       1b
2:  sub     x12, x20, x21               // length
    adr     x13, words
3:  ldrb    w14, [x13]                  // entry: length, name, handler index
    cbz     w14, p_unknown
    cmp     x14, x12
    b.ne    5f
    mov     x15, #0
4:  ldrb    w2, [x21, x15]
    add     x3, x13, x15
    ldrb    w3, [x3, #1]
    cmp     w2, w3
    b.ne    5f
    add     x15, x15, #1
    cmp     x15, x12
    b.lo    4b
    add     x3, x13, x12
    ldrb    w3, [x3, #1]                // handler index
    b       p_word_found
5:  add     x13, x13, x14
    add     x13, x13, #2
    b       3b
p_unknown:
    mov     x20, x21
    mov     x0, #E_NAME
    b       calc_raise
p_word_found:
    cmp     w3, #1
    b.eq    w_sqrt
    cmp     w3, #2
    b.eq    w_pi
    cmp     w3, #3
    b.eq    w_e
    cmp     w3, #4
    b.eq    w_ans
w_mem:
    adrp    x9, calc_mem
    ldr     d0, [x9, :lo12:calc_mem]
    b       p_done
w_pi:
    ldr     d0, C_PI
    b       p_done
w_e:
    ldr     d0, C_E
    b       p_done
w_ans:
    adrp    x9, calc_ans
    ldr     d0, [x9, :lo12:calc_ans]
    b       p_done
w_sqrt:
    bl      parse_postfix
    fcmp    d0, #0.0
    b.pl    1f
    mov     x0, #E_SQRT
    b       calc_raise
1:  fsqrt   d0, d0
p_done:
    ldr     x21, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

.section .rodata
.balign 8
C_INF_E: .quad 0x7FF0000000000000
// length, name, handler (1 sqrt, 2 pi, 3 e, 4 ans, 5 memory); 0 ends the list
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
