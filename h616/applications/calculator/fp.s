// fp.s - double-precision helpers for the calculator (AArch64 FP/SIMD),
// ported from the K230 (RV64 F/D) version with the same algorithms.
//   parse_number   decimal text -> double
//   fmt_double     double -> text, 12 significant digits
//   pow10          10^k
//   fpow, fexp, fln  power, exponential and natural logarithm
// parse_number, fpow and fexp report errors through calc_raise (eval.s).
// Register use: x20 is the parser's text pointer (shared with eval.s);
// x9-x17 and d16-d23 are scratch; d8, d9 and x19-x23 are saved when used.

.include "calc.inc"

.section .text
.global parse_number, fmt_double, pow10, fpow, fexp, fln

// pow10(x0 = k >= 0) -> d0 = 10^k (exact up to 10^22; inf beyond 10^308)
// Clobbers x0, x10, d16.
pow10:
    fmov    d0, #1.0
    adr     x10, pow10_table
    cmp     x0, #512
    b.hs    3f
1:  cbz     x0, 2f
    tbz     x0, #0, 4f
    ldr     d16, [x10]
    fmul    d0, d0, d16
4:  lsr     x0, x0, #1
    add     x10, x10, #8
    b       1b
2:  ret
3:  ldr     d0, C_INF
    ret

// parse_number(): parse the number at x20, advance x20, -> d0.
// Digits, an optional point, an optional exponent (e, e+N, e-N).
parse_number:
    stp     x29, x30, [sp, #-32]!
    mov     x9, #0                      // mantissa
    mov     x10, #0                     // decimal exponent
    mov     x11, #0                     // seen a digit
    mov     x12, #0                     // seen the point
    mov     x13, #10
    ldr     x15, =100000000000000000    // 1e17: keep at most 18 digits
1:  ldrb    w14, [x20]
    cmp     w14, #'.'
    b.eq    3f
    sub     w16, w14, #'0'
    cmp     w16, #10
    b.hs    4f                          // not a digit
    mov     x11, #1
    cmp     x9, x15
    b.hs    2f                          // mantissa full: digit is dropped
    madd    x9, x9, x13, x16
    cbz     x12, 5f
    sub     x10, x10, #1                // digit after the point
    b       5f
2:  cbnz    x12, 5f                     // dropped digit after the point: nothing
    add     x10, x10, #1                // dropped digit before the point: x10
5:  add     x20, x20, #1
    b       1b
3:  cbnz    x12, 4f                     // a second point ends the number
    mov     x12, #1
    add     x20, x20, #1
    b       1b
4:  cbnz    x11, 6f
    mov     x0, #E_SYNTAX               // a lone "."
    b       calc_raise
6:  // exponent part: 'e' followed by an optional sign and at least one digit
    cmp     w14, #'e'
    b.ne    9f
    add     x3, x20, #1
    mov     x4, #1                      // sign
    ldrb    w14, [x3]
    cmp     w14, #'+'
    b.eq    7f
    cmp     w14, #'-'
    b.ne    8f
    mov     x4, #-1
7:  add     x3, x3, #1
    ldrb    w14, [x3]
8:  sub     w16, w14, #'0'
    cmp     w16, #10
    b.hs    9f                          // no digit: the 'e' is not ours
    mov     x5, #0
    ldr     x17, =100000
10: ldrb    w14, [x3]
    sub     w16, w14, #'0'
    cmp     w16, #10
    b.hs    11f
    cmp     x5, x17
    b.hs    12f                         // cap; the result is out of range anyway
    madd    x5, x5, x13, x16
12: add     x3, x3, #1
    b       10b
11: mul     x5, x5, x4
    add     x10, x10, x5
    mov     x20, x3
9:  // value = mantissa * 10^x10
    ucvtf   d0, x9
    cbz     x9, 20f
    tbnz    x10, #63, 13f
    cmp     x10, #400
    b.ge    14f
    str     d0, [sp, #16]
    mov     x0, x10
    bl      pow10
    ldr     d16, [sp, #16]
    fmul    d0, d16, d0
    b       15f
13: neg     x10, x10
    cmp     x10, #400
    b.ge    16f                         // far below the smallest double: 0
    cmp     x10, #300
    b.lt    17f
    ldr     d16, C_1E300
    fdiv    d0, d0, d16
    sub     x10, x10, #300
17: str     d0, [sp, #16]
    mov     x0, x10
    bl      pow10
    ldr     d16, [sp, #16]
    fdiv    d0, d16, d0
15: fabs    d16, d0
    ldr     d17, C_INF
    fcmp    d16, d17
    b.eq    14f                         // out of the double range
20: ldp     x29, x30, [sp], #32
    ret
16: movi    d0, #0
    b       20b
14: mov     x0, #E_RANGE
    b       calc_raise

// put_uint_digits(x0 = value, x1 = minimum digits, x2 = out) -> x0 = end
// Writes the decimal digits of x0, zero padded to x1 digits. Leaf.
put_uint_digits:
    sub     sp, sp, #32
    add     x9, sp, #32                 // digits built backwards at sp..sp+31
    mov     x10, #10
    mov     x11, #0
1:  udiv    x12, x0, x10
    msub    x13, x12, x10, x0
    mov     x0, x12
    add     w13, w13, #'0'
    strb    w13, [x9, #-1]!
    add     x11, x11, #1
    cbnz    x0, 1b
    cmp     x11, x1
    b.lt    1b                          // keep padding with zeros
    add     x10, sp, #32
2:  cmp     x9, x10
    b.hs    3f
    ldrb    w13, [x9], #1
    strb    w13, [x2], #1
    b       2b
3:  mov     x0, x2
    add     sp, sp, #32
    ret

// fmt_double(d0 = value, x0 = buffer of at least 32 bytes) -> x0 = length
// Up to 12 significant digits; fixed notation for 1e-6 <= |x| < 1e12,
// otherwise d.ddddde+NN. Trailing zeros are dropped.
// Frame: x29/x30, x19/x21, x22/x23, d8, scratch slot at 56, digits at 64.
fmt_double:
    stp     x29, x30, [sp, #-112]!
    stp     x19, x21, [sp, #16]
    stp     x22, x23, [sp, #32]
    str     d8, [sp, #48]
    mov     x19, x0                     // write pointer
    mov     x21, x0                     // start
    fcmp    d0, d0
    b.vs    fmt_nan
    fabs    d16, d0
    ldr     d17, C_INF
    fcmp    d16, d17
    b.eq    fmt_inf
    fcmp    d0, #0.0
    b.eq    fmt_zero
    fmov    d8, d0
    fmov    x9, d0
    tbz     x9, #63, 1f
    mov     w10, #'-'
    strb    w10, [x19], #1
    fabs    d8, d8
1:  ldr     d16, C_1E12
    fcmp    d8, d16
    b.ge    fmt_sci
    ldr     d16, C_1EM6
    fcmp    d8, d16
    b.mi    fmt_sci
    // fixed: x22 = number of decimals
    fmov    d16, #1.0
    fmov    d17, #10.0
    mov     x10, #0                     // integer digits
    fmov    d18, d16
2:  fcmp    d8, d18
    b.mi    3f
    fmul    d18, d18, d17
    add     x10, x10, #1
    b       2b
3:  mov     x22, #12
    sub     x22, x22, x10
    cbnz    x10, 5f
    fmul    d18, d8, d17                // leading zeros after the point
4:  fcmp    d18, d16
    b.ge    5f
    fmul    d18, d18, d17
    add     x22, x22, #1
    b       4b
5:  mov     x0, x22
    bl      pow10
    fmul    d0, d8, d0
    fcvtnu  x23, d0                     // x23 = scaled integer, nearest even
    // digits of x23, at least x22+1 of them, into the scratch area
    mov     x0, x23
    add     x1, x22, #1
    add     x2, sp, #64
    bl      put_uint_digits             // x0 = end
    add     x13, sp, #64
    sub     x9, x0, x13                 // total digits
    sub     x10, x9, x22                // integer digits
    mov     x11, x13
    add     x12, x13, x10               // start of the fraction digits
6:  cmp     x11, x12                    // integer part
    b.hs    7f
    ldrb    w14, [x11], #1
    strb    w14, [x19], #1
    b       6b
7:  mov     x14, x0                     // fraction, without trailing zeros
8:  cmp     x14, x12
    b.ls    10f
    ldurb   w15, [x14, #-1]
    cmp     w15, #'0'
    b.ne    9f
    sub     x14, x14, #1
    b       8b
9:  mov     w15, #'.'
    strb    w15, [x19], #1
11: cmp     x12, x14
    b.hs    10f
    ldrb    w15, [x12], #1
    strb    w15, [x19], #1
    b       11b
10: b       fmt_end

fmt_sci:
    // find e with 1 <= x / 10^e < 10, then m = x / 10^e
    fmov    d16, #1.0
    fmov    d17, #10.0
    mov     x22, #0
    fmov    d18, d8
1:  fcmp    d18, d17
    b.mi    2f
    fdiv    d18, d18, d17
    add     x22, x22, #1
    b       1b
2:  fcmp    d18, d16
    b.ge    3f
    fmul    d18, d18, d17
    sub     x22, x22, #1
    b       2b
3:  tbnz    x22, #63, 4f
    mov     x0, x22
    bl      pow10
    fdiv    d0, d8, d0
    b       5f
4:  fmov    d19, d8
    neg     x0, x22
    cmp     x0, #300
    b.lt    6f
    ldr     d16, C_1E300
    fmul    d19, d19, d16
    sub     x0, x0, #300
6:  str     d19, [sp, #56]
    bl      pow10
    ldr     d19, [sp, #56]
    fmul    d0, d19, d0
5:  ldr     d16, C_1E11
    fmul    d0, d0, d16
    fcvtnu  x23, d0                     // 12 digits, 1e11 <= x23 < 1e12
    ldr     x9, =1000000000000
    cmp     x23, x9
    b.lo    7f
    mov     x10, #10
    udiv    x23, x23, x10
    add     x22, x22, #1
7:  ldr     x9, =100000000000
    cmp     x23, x9
    b.hs    8f
    mov     x10, #10
    mul     x23, x23, x10
    sub     x22, x22, #1
8:  mov     x0, x23
    mov     x1, #12
    add     x2, sp, #64
    bl      put_uint_digits
    ldrb    w9, [sp, #64]               // first digit
    strb    w9, [x19], #1
    add     x14, sp, #76                // end of the 12 digits
    add     x13, sp, #65
9:  cmp     x14, x13
    b.ls    11f
    ldurb   w15, [x14, #-1]
    cmp     w15, #'0'
    b.ne    10f
    sub     x14, x14, #1
    b       9b
10: mov     w15, #'.'
    strb    w15, [x19], #1
    add     x12, sp, #65
12: cmp     x12, x14
    b.hs    11f
    ldrb    w15, [x12], #1
    strb    w15, [x19], #1
    b       12b
11: mov     w9, #'e'
    strb    w9, [x19], #1
    tbz     x22, #63, 13f
    mov     w9, #'-'
    strb    w9, [x19], #1
    neg     x22, x22
    b       14f
13: mov     w9, #'+'
    strb    w9, [x19], #1
14: mov     x0, x22
    mov     x1, #2
    mov     x2, x19
    bl      put_uint_digits
    mov     x19, x0
    b       fmt_end

fmt_nan:
    adr     x9, s_nan
    b       fmt_copy
fmt_inf:
    fmov    x10, d0
    adr     x9, s_inf
    tbz     x10, #63, fmt_copy
    adr     x9, s_minf
    b       fmt_copy
fmt_zero:
    adr     x9, s_zero
fmt_copy:
    ldrb    w10, [x9], #1
    cbz     w10, fmt_end
    strb    w10, [x19], #1
    b       fmt_copy
fmt_end:
    strb    wzr, [x19]
    sub     x0, x19, x21
    ldr     d8, [sp, #48]
    ldp     x22, x23, [sp, #32]
    ldp     x19, x21, [sp, #16]
    ldp     x29, x30, [sp], #112
    ret

// fln(d0 = x > 0) -> d0 = ln x. Leaf.
// x = m * 2^e with sqrt(1/2) < m <= sqrt(2); ln m = 2 atanh((m-1)/(m+1)).
fln:
    fmov    x9, d0
    ubfx    x10, x9, #52, #11
    mov     x14, #0
    cbnz    x10, 1f
    ldr     d16, C_2P54                 // subnormal: scale up first
    fmul    d0, d0, d16
    fmov    x9, d0
    ubfx    x10, x9, #52, #11
    mov     x14, #-54
1:  sub     x10, x10, #1023
    add     x10, x10, x14               // e
    and     x9, x9, #0x000FFFFFFFFFFFFF
    orr     x9, x9, #0x3FF0000000000000
    fmov    d17, x9                     // m in [1, 2)
    ldr     d18, C_SQRT2
    fcmp    d17, d18
    b.le    2f
    fmov    d19, #0.5
    fmul    d17, d17, d19
    add     x10, x10, #1
2:  fmov    d19, #1.0
    fsub    d20, d17, d19
    fadd    d21, d17, d19
    fdiv    d20, d20, d21               // s
    fmul    d21, d20, d20               // s^2
    mov     x11, #31                    // sum_{k=0..15} s^(2k) / (2k+1), Horner
    scvtf   d22, x11
    fdiv    d23, d19, d22               // acc = 1/31
3:  subs    x11, x11, #2
    b.le    4f
    scvtf   d22, x11
    fdiv    d22, d19, d22
    fmadd   d23, d23, d21, d22          // acc = acc * s^2 + 1/k
    b       3b
4:  fmul    d23, d23, d20
    fadd    d23, d23, d23               // ln m
    scvtf   d16, x10
    ldr     d17, C_LN2_LO
    fmadd   d23, d16, d17, d23          // e*ln2_lo + ln m
    ldr     d17, C_LN2_HI
    fmadd   d0, d16, d17, d23           // + e*ln2_hi
    ret

// fexp(d0 = z) -> d0 = e^z; raises E_OVERFLOW above the double range. Leaf.
fexp:
    ldr     d16, C_EXP_MAX
    fcmp    d0, d16
    b.gt    9f
    ldr     d16, C_EXP_MIN
    fcmp    d0, d16
    b.mi    8f
    ldr     d16, C_INV_LN2
    fmul    d17, d0, d16
    fcvtns  x10, d17                    // k
    scvtf   d17, x10
    ldr     d18, C_LN2_HI
    fmsub   d19, d17, d18, d0           // r = z - k*ln2_hi
    ldr     d18, C_LN2_LO
    fmsub   d19, d17, d18, d19          //   - k*ln2_lo
    fmov    d20, #1.0
    fmov    d21, d20                    // acc = 1
    mov     x11, #22                    // acc = 1 + (r/i) * acc, i = 22..1
1:  scvtf   d22, x11
    fdiv    d22, d19, d22
    fmadd   d21, d22, d21, d20
    subs    x11, x11, #1
    b.ne    1b
    mov     x12, #1000                  // scale by 2^k in steps that stay normal
2:  cmp     x10, x12
    b.le    3f
    ldr     d16, C_2P1000
    fmul    d21, d21, d16
    sub     x10, x10, x12
    b       2b
3:  neg     x13, x12
4:  cmp     x10, x13
    b.ge    5f
    ldr     d16, C_2M1000
    fmul    d21, d21, d16
    add     x10, x10, x12
    b       4b
5:  add     x10, x10, #1023
    lsl     x10, x10, #52
    fmov    d16, x10
    fmul    d0, d21, d16
    ret
8:  movi    d0, #0
    ret
9:  mov     x0, #E_OVERFLOW
    b       calc_raise

// fpow(d0 = x, d1 = y) -> d0 = x^y
fpow:
    stp     x29, x30, [sp, #-48]!
    stp     d8, d9, [sp, #16]
    str     x21, [sp, #32]
    fmov    d8, d0
    fmov    d9, d1
    mov     x21, #0                     // 1: result is negative
    // y an integer with |y| < 2^53?
    fabs    d16, d9
    ldr     d17, C_2P53
    fcmp    d16, d17
    b.ge    pow_check_zero              // |y| >= 2^53: an even integer
    fcvtzs  x10, d9
    scvtf   d18, x10
    fcmp    d18, d9
    b.ne    pow_frac
    // integer exponent x10
    fcmp    d8, #0.0
    b.ne    1f
    tbz     x10, #63, 1f                // 0^negative
    mov     x0, #E_DIV0
    b       calc_raise
1:  cmp     x10, #0
    cneg    x11, x10, lt                // x11 = |n|
    cmp     x11, #1024
    b.hi    pow_explog_int
    fmov    d0, #1.0                    // binary powering, exact for small cases
    fmov    d20, d8
4:  cbz     x11, 5f
    tbz     x11, #0, 6f
    fmul    d0, d0, d20
6:  fmul    d20, d20, d20
    lsr     x11, x11, #1
    b       4b
5:  tbz     x10, #63, pow_done
    fmov    d16, #1.0
    fdiv    d0, d16, d0
    b       pow_done
pow_explog_int:                         // large integer exponent: sign from parity
    fcmp    d8, #0.0
    b.pl    pow_check_zero
    and     x21, x10, #1
    b       pow_check_zero
pow_frac:
    fcmp    d8, #0.0
    b.pl    pow_check_zero
    mov     x0, #E_NEGPOW
    b       calc_raise
pow_check_zero:
    fcmp    d8, #0.0
    b.ne    pow_explog
    fcmp    d9, #0.0                    // 0^y: 0 for y > 0, error for y < 0
    b.gt    7f
    mov     x0, #E_DIV0
    b       calc_raise
7:  movi    d0, #0
    b       pow_done
pow_explog:
    fabs    d0, d8
    bl      fln
    fmul    d0, d0, d9
    bl      fexp
    cbz     x21, pow_done
    fneg    d0, d0
pow_done:
    fabs    d16, d0
    ldr     d17, C_INF
    fcmp    d16, d17
    b.ne    8f
    mov     x0, #E_OVERFLOW
    b       calc_raise
8:  ldr     x21, [sp, #32]
    ldp     d8, d9, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.section .rodata
.balign 8
pow10_table: .double 1e1, 1e2, 1e4, 1e8, 1e16, 1e32, 1e64, 1e128, 1e256
.global C_ONE, C_TEN, C_HUNDRED, C_PI, C_E
C_ONE:     .double 1.0
C_HALF:    .double 0.5
C_TEN:     .double 10.0
C_HUNDRED: .double 100.0
C_1E11:    .double 1e11
C_1E12:    .double 1e12
C_1EM6:    .double 1e-6
C_1E300:   .double 1e300
C_PI:      .double 3.141592653589793
C_E:       .double 2.718281828459045
C_SQRT2:   .double 1.4142135623730951
C_2P53:    .double 9007199254740992.0
C_INV_LN2: .double 1.4426950408889634
C_EXP_MAX: .double 709.782712893384
C_EXP_MIN: .double -745.2
C_LN2_HI:  .quad 0x3FE62E42FEE00000
C_LN2_LO:  .quad 0x3DEA39EF35793C76
C_2P54:    .quad 0x4350000000000000
C_2P1000:  .quad 0x7E70000000000000
C_2M1000:  .quad 0x0170000000000000
C_INF:     .quad 0x7FF0000000000000
s_nan:  .asciz "nan"
s_inf:  .asciz "inf"
s_minf: .asciz "-inf"
s_zero: .asciz "0"
.ltorg
