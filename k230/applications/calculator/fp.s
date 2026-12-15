# fp.s - double-precision helpers for the calculator (RV64 F/D instructions).
#   parse_number   decimal text -> double
#   fmt_double     double -> text, 12 significant digits
#   pow10          10^k
#   fpow, fexp, fln  power, exponential and natural logarithm
# parse_number, fpow and fexp report errors through calc_raise (eval.s).

.include "calc.inc"

.section .text
.global parse_number, fmt_double, pow10, fpow, fexp, fln

# pow10(a0 = k >= 0) -> fa0 = 10^k (exact up to 10^22; inf beyond 10^308)
pow10:
    fld     fa0, C_ONE, t0
    la      t1, pow10_table
    li      t2, 512
    bgeu    a0, t2, 3f
1:  beqz    a0, 2f
    andi    t2, a0, 1
    beqz    t2, 4f
    fld     ft0, 0(t1)
    fmul.d  fa0, fa0, ft0
4:  srli    a0, a0, 1
    addi    t1, t1, 8
    j       1b
2:  ret
3:  fld     fa0, C_INF, t0
    ret

# parse_number(): parse the number at s1, advance s1, -> fa0.
# Digits, an optional point, an optional exponent (e, e+N, e-N).
parse_number:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    li      t0, 0                       # mantissa
    li      t1, 0                       # decimal exponent
    li      t2, 0                       # seen a digit
    li      t3, 0                       # seen the point
    li      t6, 100000000000000000      # 1e17: keep at most 18 digits
1:  lbu     t4, 0(s1)
    li      t5, '.'
    beq     t4, t5, 3f
    addi    t5, t4, -'0'
    li      a2, 10
    bgeu    t5, a2, 4f                  # not a digit
    li      t2, 1
    bgeu    t0, t6, 2f                  # mantissa full: digit is dropped
    mul     t0, t0, a2
    add     t0, t0, t5
    beqz    t3, 5f
    addi    t1, t1, -1                  # digit after the point
    j       5f
2:  bnez    t3, 5f                      # dropped digit after the point: nothing
    addi    t1, t1, 1                   # dropped digit before the point: x10
5:  addi    s1, s1, 1
    j       1b
3:  bnez    t3, 4f                      # a second point ends the number
    li      t3, 1
    addi    s1, s1, 1
    j       1b
4:  bnez    t2, 6f
    li      a0, E_SYNTAX                # a lone "."
    j       calc_raise
6:  # exponent part: 'e' followed by optional sign and at least one digit
    li      t5, 'e'
    bne     t4, t5, 9f
    addi    a3, s1, 1
    li      a4, 1                       # sign
    lbu     t4, 0(a3)
    li      t5, '+'
    beq     t4, t5, 7f
    li      t5, '-'
    bne     t4, t5, 8f
    li      a4, -1
7:  addi    a3, a3, 1
    lbu     t4, 0(a3)
8:  addi    t5, t4, -'0'
    li      a2, 10
    bgeu    t5, a2, 9f                  # no digit: the 'e' is not ours
    li      a5, 0
10: lbu     t4, 0(a3)
    addi    t5, t4, -'0'
    bgeu    t5, a2, 11f
    li      t4, 100000
    bgeu    a5, t4, 12f                 # cap; the result is out of range anyway
    mul     a5, a5, a2
    add     a5, a5, t5
12: addi    a3, a3, 1
    j       10b
11: mul     a5, a5, a4
    add     t1, t1, a5
    mv      s1, a3
9:  # value = mantissa * 10^t1
    fcvt.d.lu fa0, t0
    beqz    t0, 20f
    bltz    t1, 13f
    li      t4, 400
    bge     t1, t4, 14f
    fsd     fa0, 8(sp)
    mv      a0, t1
    call    pow10
    fld     ft0, 8(sp)
    fmul.d  fa0, ft0, fa0
    j       15f
13: neg     t1, t1
    li      t4, 400
    bge     t1, t4, 16f                 # far below the smallest double: 0
    li      t4, 300
    blt     t1, t4, 17f
    fld     ft0, C_1E300, t4
    fdiv.d  fa0, fa0, ft0
    addi    t1, t1, -300
17: fsd     fa0, 8(sp)
    mv      a0, t1
    call    pow10
    fld     ft0, 8(sp)
    fdiv.d  fa0, ft0, fa0
15: fclass.d t4, fa0
    andi    t4, t4, 0x81                # +-inf
    bnez    t4, 14f
20: ld      ra, 0(sp)
    addi    sp, sp, 16
    ret
16: fmv.d.x fa0, zero
    j       20b
14: li      a0, E_RANGE
    j       calc_raise

# put_uint_digits(a0 = value, a1 = minimum digits, a2 = out) -> a0 = end of digits
# Writes the decimal digits of a0, zero padded to a1 digits.
put_uint_digits:
    addi    sp, sp, -32
    mv      t0, sp                      # digits built backwards at sp..sp+31
    addi    t0, t0, 32
    li      t1, 10
    li      t2, 0
1:  remu    t3, a0, t1
    divu    a0, a0, t1
    addi    t3, t3, '0'
    addi    t0, t0, -1
    sb      t3, 0(t0)
    addi    t2, t2, 1
    bnez    a0, 1b
    blt     t2, a1, 1b                  # keep padding with zeros
    addi    t1, sp, 32
2:  bgeu    t0, t1, 3f
    lbu     t3, 0(t0)
    sb      t3, 0(a2)
    addi    a2, a2, 1
    addi    t0, t0, 1
    j       2b
3:  mv      a0, a2
    addi    sp, sp, 32
    ret

# fmt_double(fa0 = value, a0 = buffer of at least 32 bytes) -> a0 = length
# Up to 12 significant digits; fixed notation for 1e-6 <= |x| < 1e12,
# otherwise d.ddddde+NN. Trailing zeros are dropped.
fmt_double:
    addi    sp, sp, -80
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s2, 16(sp)
    sd      s3, 24(sp)
    sd      s4, 32(sp)
    fsd     fs0, 40(sp)
    mv      s0, a0                      # write pointer
    mv      s2, a0                      # start
    fclass.d t0, fa0
    andi    t1, t0, 0x300               # NaN
    bnez    t1, fmt_nan
    andi    t1, t0, 0x81                # inf
    bnez    t1, fmt_inf
    andi    t1, t0, 0x18                # +-0
    bnez    t1, fmt_zero
    fmv.d   fs0, fa0
    fmv.x.d t0, fs0
    bgez    t0, 1f
    li      t1, '-'
    sb      t1, 0(s0)
    addi    s0, s0, 1
    fabs.d  fs0, fs0
1:  fld     ft0, C_1E12, t0
    fle.d   t1, ft0, fs0
    bnez    t1, fmt_sci
    fld     ft0, C_1EM6, t0
    flt.d   t1, fs0, ft0
    bnez    t1, fmt_sci
    # fixed: s3 = number of decimals
    fld     ft0, C_ONE, t0
    fld     ft1, C_TEN, t0
    li      t2, 0                       # integer digits
    fmv.d   ft2, ft0
2:  flt.d   t1, fs0, ft2
    bnez    t1, 3f
    fmul.d  ft2, ft2, ft1
    addi    t2, t2, 1
    j       2b
3:  li      s3, 12
    sub     s3, s3, t2
    bnez    t2, 5f
    fmul.d  ft2, fs0, ft1               # leading zeros after the point
4:  flt.d   t1, ft2, ft0
    beqz    t1, 5f
    fmul.d  ft2, ft2, ft1
    addi    s3, s3, 1
    j       4b
5:  mv      a0, s3
    call    pow10
    fmul.d  fa0, fs0, fa0
    fcvt.lu.d s4, fa0, rne              # s4 = scaled integer
    # digits of s4, at least s3+1 of them, into the scratch area at sp+48
    mv      a0, s4
    addi    a1, s3, 1
    addi    a2, sp, 48
    addi    t5, sp, 48
    sd      t5, 72(sp)
    call    put_uint_digits             # a0 = end
    ld      t5, 72(sp)
    sub     t0, a0, t5                  # total digits
    sub     t1, t0, s3                  # integer digits
    # integer part
    mv      t2, t5
    add     t3, t5, t1
6:  bgeu    t2, t3, 7f
    lbu     t4, 0(t2)
    sb      t4, 0(s0)
    addi    s0, s0, 1
    addi    t2, t2, 1
    j       6b
7:  # fraction, without trailing zeros
    mv      t4, a0                      # end
8:  bleu    t4, t3, 10f
    lbu     t6, -1(t4)
    li      a3, '0'
    bne     t6, a3, 9f
    addi    t4, t4, -1
    j       8b
9:  li      a3, '.'
    sb      a3, 0(s0)
    addi    s0, s0, 1
11: bgeu    t3, t4, 10f
    lbu     t6, 0(t3)
    sb      t6, 0(s0)
    addi    s0, s0, 1
    addi    t3, t3, 1
    j       11b
10: j       fmt_end

fmt_sci:
    # find e with 1 <= x / 10^e < 10, then m = x / 10^e
    fld     ft0, C_ONE, t0
    fld     ft1, C_TEN, t0
    li      s3, 0
    fmv.d   ft2, fs0
1:  fle.d   t1, ft1, ft2
    beqz    t1, 2f
    fdiv.d  ft2, ft2, ft1
    addi    s3, s3, 1
    j       1b
2:  flt.d   t1, ft2, ft0
    beqz    t1, 3f
    fmul.d  ft2, ft2, ft1
    addi    s3, s3, -1
    j       2b
3:  bltz    s3, 4f
    mv      a0, s3
    call    pow10
    fdiv.d  fa0, fs0, fa0
    j       5f
4:  fmv.d   ft3, fs0
    neg     a0, s3
    li      t1, 300
    blt     a0, t1, 6f
    fld     ft0, C_1E300, t0
    fmul.d  ft3, ft3, ft0
    addi    a0, a0, -300
6:  fsd     ft3, 72(sp)
    call    pow10
    fld     ft3, 72(sp)
    fmul.d  fa0, ft3, fa0
5:  fld     ft0, C_1E11, t0
    fmul.d  fa0, fa0, ft0
    fcvt.lu.d s4, fa0, rne              # 12 digits, 1e11 <= s4 < 1e12
    li      t0, 1000000000000
    bltu    s4, t0, 7f
    li      t1, 10
    divu    s4, s4, t1
    addi    s3, s3, 1
7:  li      t0, 100000000000
    bgeu    s4, t0, 8f
    li      t1, 10
    mul     s4, s4, t1
    addi    s3, s3, -1
8:  mv      a0, s4
    li      a1, 12
    addi    a2, sp, 48
    call    put_uint_digits
    lbu     t0, 48(sp)                  # first digit
    sb      t0, 0(s0)
    addi    s0, s0, 1
    addi    t4, sp, 60                  # end of the 12 digits
9:  addi    t5, sp, 49
    bleu    t4, t5, 11f
    lbu     t6, -1(t4)
    li      a3, '0'
    bne     t6, a3, 10f
    addi    t4, t4, -1
    j       9b
10: li      a3, '.'
    sb      a3, 0(s0)
    addi    s0, s0, 1
    addi    t3, sp, 49
12: bgeu    t3, t4, 11f
    lbu     t6, 0(t3)
    sb      t6, 0(s0)
    addi    s0, s0, 1
    addi    t3, t3, 1
    j       12b
11: li      t0, 'e'
    sb      t0, 0(s0)
    addi    s0, s0, 1
    bgez    s3, 13f
    li      t0, '-'
    sb      t0, 0(s0)
    addi    s0, s0, 1
    neg     s3, s3
    j       14f
13: li      t0, '+'
    sb      t0, 0(s0)
    addi    s0, s0, 1
14: mv      a0, s3
    li      a1, 2
    mv      a2, s0
    call    put_uint_digits
    mv      s0, a0
    j       fmt_end

fmt_nan:
    la      t0, s_nan
    j       fmt_copy
fmt_inf:
    fmv.x.d t1, fa0
    la      t0, s_inf
    bgez    t1, fmt_copy
    la      t0, s_minf
    j       fmt_copy
fmt_zero:
    la      t0, s_zero
fmt_copy:
    lbu     t1, 0(t0)
    beqz    t1, fmt_end
    sb      t1, 0(s0)
    addi    s0, s0, 1
    addi    t0, t0, 1
    j       fmt_copy
fmt_end:
    sb      zero, 0(s0)
    sub     a0, s0, s2
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s2, 16(sp)
    ld      s3, 24(sp)
    ld      s4, 32(sp)
    fld     fs0, 40(sp)
    addi    sp, sp, 80
    ret

# fln(fa0 = x > 0) -> fa0 = ln x
# x = m * 2^e with sqrt(1/2) < m <= sqrt(2); ln m = 2 atanh((m-1)/(m+1)).
fln:
    fmv.x.d t0, fa0
    srli    t1, t0, 52
    andi    t1, t1, 0x7FF
    li      t5, 0
    bnez    t1, 1f
    fld     ft0, C_2P54, t2             # subnormal: scale up first
    fmul.d  fa0, fa0, ft0
    fmv.x.d t0, fa0
    srli    t1, t0, 52
    andi    t1, t1, 0x7FF
    li      t5, -54
1:  addi    t1, t1, -1023
    add     t1, t1, t5                  # e
    li      t2, 0x000FFFFFFFFFFFFF
    and     t0, t0, t2
    li      t2, 0x3FF0000000000000
    or      t0, t0, t2
    fmv.d.x ft1, t0                     # m in [1, 2)
    fld     ft2, C_SQRT2, t2
    flt.d   t3, ft2, ft1
    beqz    t3, 2f
    fld     ft3, C_HALF, t2
    fmul.d  ft1, ft1, ft3
    addi    t1, t1, 1
2:  fld     ft3, C_ONE, t2
    fsub.d  ft4, ft1, ft3
    fadd.d  ft5, ft1, ft3
    fdiv.d  ft4, ft4, ft5               # s
    fmul.d  ft5, ft4, ft4               # s^2
    li      t3, 31                      # sum_{k=0..15} s^(2k) / (2k+1), Horner
    fcvt.d.l ft6, t3
    fdiv.d  ft7, ft3, ft6               # acc = 1/31
3:  addi    t3, t3, -2
    blez    t3, 4f
    fcvt.d.l ft6, t3
    fdiv.d  ft6, ft3, ft6
    fmadd.d ft7, ft7, ft5, ft6          # acc = acc * s^2 + 1/k
    j       3b
4:  fmul.d  ft7, ft7, ft4
    fadd.d  ft7, ft7, ft7               # ln m
    fcvt.d.l ft0, t1
    fld     ft1, C_LN2_LO, t2
    fmadd.d ft7, ft0, ft1, ft7          # e*ln2_lo + ln m
    fld     ft1, C_LN2_HI, t2
    fmadd.d fa0, ft0, ft1, ft7          # + e*ln2_hi
    ret

# fexp(fa0 = z) -> fa0 = e^z; raises E_OVERFLOW above the double range
fexp:
    fld     ft0, C_EXP_MAX, t0
    flt.d   t1, ft0, fa0
    bnez    t1, 9f
    fld     ft0, C_EXP_MIN, t0
    flt.d   t1, fa0, ft0
    bnez    t1, 8f
    fld     ft0, C_INV_LN2, t0
    fmul.d  ft1, fa0, ft0
    fcvt.l.d t1, ft1, rne               # k
    fcvt.d.l ft1, t1
    fld     ft2, C_LN2_HI, t0
    fnmsub.d ft3, ft1, ft2, fa0         # r = z - k*ln2_hi
    fld     ft2, C_LN2_LO, t0
    fnmsub.d ft3, ft1, ft2, ft3         #   - k*ln2_lo
    fld     ft4, C_ONE, t0
    fmv.d   ft5, ft4                    # acc = 1
    li      t2, 22                      # acc = 1 + (r/i) * acc, i = 22..1
1:  fcvt.d.l ft6, t2
    fdiv.d  ft6, ft3, ft6
    fmadd.d ft5, ft6, ft5, ft4
    addi    t2, t2, -1
    bnez    t2, 1b
    li      t3, 1000                    # scale by 2^k in steps that stay normal
2:  ble     t1, t3, 3f
    fld     ft0, C_2P1000, t0
    fmul.d  ft5, ft5, ft0
    sub     t1, t1, t3
    j       2b
3:  neg     t4, t3
4:  bge     t1, t4, 5f
    fld     ft0, C_2M1000, t0
    fmul.d  ft5, ft5, ft0
    add     t1, t1, t3
    j       4b
5:  addi    t1, t1, 1023
    slli    t1, t1, 52
    fmv.d.x ft0, t1
    fmul.d  fa0, ft5, ft0
    ret
8:  fmv.d.x fa0, zero
    ret
9:  li      a0, E_OVERFLOW
    j       calc_raise

# fpow(fa0 = x, fa1 = y) -> fa0 = x^y
fpow:
    addi    sp, sp, -48
    sd      ra, 0(sp)
    fsd     fs0, 8(sp)
    fsd     fs1, 16(sp)
    sd      s2, 24(sp)
    fmv.d   fs0, fa0
    fmv.d   fs1, fa1
    li      s2, 0                       # 1: result is negative
    # y an integer with |y| < 2^53?
    fabs.d  ft0, fs1
    fld     ft1, C_2P53, t0
    fle.d   t1, ft1, ft0
    bnez    t1, pow_bigint              # |y| >= 2^53: an even integer
    fcvt.l.d t2, fs1, rtz
    fcvt.d.l ft2, t2
    feq.d   t1, ft2, fs1
    beqz    t1, pow_frac
    # integer exponent t2
    fmv.d.x ft3, zero
    feq.d   t1, fs0, ft3
    beqz    t1, 1f
    bgez    t2, 1f                      # 0^negative
    li      a0, E_DIV0
    j       calc_raise
1:  bgez    t2, 2f
    neg     t3, t2
    j       3f
2:  mv      t3, t2                      # t3 = |n|
3:  li      t4, 1024
    bgtu    t3, t4, pow_explog_int
    fld     fa0, C_ONE, t0              # binary powering, exact for small cases
    fmv.d   ft4, fs0
4:  beqz    t3, 5f
    andi    t5, t3, 1
    beqz    t5, 6f
    fmul.d  fa0, fa0, ft4
6:  fmul.d  ft4, ft4, ft4
    srli    t3, t3, 1
    j       4b
5:  bgez    t2, pow_done
    fld     ft0, C_ONE, t0
    fdiv.d  fa0, ft0, fa0
    j       pow_done
pow_explog_int:                         # large integer exponent: sign from parity
    fmv.d.x ft3, zero
    flt.d   t1, fs0, ft3
    beqz    t1, pow_check_zero
    andi    s2, t2, 1
    j       pow_check_zero
pow_bigint:
    j       pow_check_zero
pow_frac:
    fmv.d.x ft3, zero
    flt.d   t1, fs0, ft3
    beqz    t1, pow_check_zero
    li      a0, E_NEGPOW
    j       calc_raise
pow_check_zero:
    fmv.d.x ft3, zero
    feq.d   t1, fs0, ft3
    beqz    t1, pow_explog
    flt.d   t1, ft3, fs1                # 0^y: 0 for y > 0, error for y < 0
    bnez    t1, 7f
    li      a0, E_DIV0
    j       calc_raise
7:  fmv.d.x fa0, zero
    j       pow_done
pow_explog:
    fabs.d  fa0, fs0
    call    fln
    fmul.d  fa0, fa0, fs1
    call    fexp
    beqz    s2, pow_done
    fneg.d  fa0, fa0
pow_done:
    fclass.d t0, fa0
    andi    t0, t0, 0x81
    beqz    t0, 8f
    li      a0, E_OVERFLOW
    j       calc_raise
8:  ld      ra, 0(sp)
    fld     fs0, 8(sp)
    fld     fs1, 16(sp)
    ld      s2, 24(sp)
    addi    sp, sp, 48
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
C_LN2_HI:  .dword 0x3FE62E42FEE00000
C_LN2_LO:  .dword 0x3DEA39EF35793C76
C_2P54:    .dword 0x4350000000000000
C_2P1000:  .dword 0x7E70000000000000
C_2M1000:  .dword 0x0170000000000000
C_INF:     .dword 0x7FF0000000000000
s_nan:  .asciz "nan"
s_inf:  .asciz "inf"
s_minf: .asciz "-inf"
s_zero: .asciz "0"
