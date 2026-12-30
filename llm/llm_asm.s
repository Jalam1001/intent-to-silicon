// llm_asm.s - language model application for Intent to Silicon (EL0, no OS),
// written by hand in ARM64 assembly (v0.6).
//
// The same program as llm/llm.c (the v0.5 C engine, a freestanding port of
// karpathy/llama2.c run.c, MIT licence, see llm/LICENSE-llama2.c): Llama-2
// transformer forward pass, BPE tokenizer, sampler and console. Every
// floating-point step is done in the same order and with the same rounding as
// the C build (GCC -O2 fuses a*b+c into one FMA; the same steps are FMAs here),
// so both engines write the same stories, token for token, at any temperature
// and seed. What is done differently, without changing any result:
//   - matmul works on four weight rows at once (the input is loaded once for
//     four rows); each row keeps the C engine's two NEON accumulators and its
//     final lane sum ((l0+l1)+(l2+l3)).
//   - the RoPE rotation table (cos, sin for each pair in a head) is computed
//     once per token instead of once per layer: it depends only on the
//     position and the pair, not on the layer.
//   - the attention value sum, the rmsnorm scaling and the residual adds use
//     NEON lanes; each lane does exactly the scalar operation of the C engine.
// Nothing outside the project is linked: system calls go to the kernel
// directly, applications/lib/ulib.s gives read/write/exit.

.include "app.inc"
.equ SYS_I2S_MODEL, 500
.equ SYS_I2S_TICKS, 501
.equ APPF_FP,       2
.equ APPF_MODEL,    4

    APP_HEADER _app_start, (APPF_FP | APPF_MODEL), "llm-stories-asm"

// ---------------------------------------------------------------- globals
// One block in .bss, always addressed through x28 (set at start, never
// changed). Ints are 32-bit, pointers and counters 64-bit.
.equ G_OLEN,     0          // bytes waiting in the output buffer
.equ G_ARENA,    8          // working memory from the kernel
.equ G_ACAP,     16
.equ G_AUSED,    24
.equ G_DIM,      32         // model shape (llama2.c Config, 7 ints)
.equ G_HID,      36
.equ G_NL,       40
.equ G_NH,       44
.equ G_NKV,      48
.equ G_VOC,      52
.equ G_SEQ,      56
.equ G_KVD,      60         // kv_dim
.equ G_KVMUL,    64
.equ G_HS,       68         // head_size
.equ G_EMB,      72         // weights, read in place from the model file
.equ G_RMS_ATT,  80
.equ G_WQ,       88
.equ G_WK,       96
.equ G_WV,       104
.equ G_WO,       112
.equ G_RMS_FFN,  120
.equ G_W1,       128
.equ G_W2,       136
.equ G_W3,       144
.equ G_RMS_FIN,  152
.equ G_WCLS,     160
.equ G_X,        168        // activations in the arena
.equ G_XB,       176
.equ G_XB2,      184
.equ G_HB,       192
.equ G_HB2,      200
.equ G_Q,        208
.equ G_KC,       216
.equ G_VC,       224
.equ G_ATT,      232
.equ G_LOGITS,   240
.equ G_PROBIDX,  248
.equ G_PIECE,    256        // tokenizer
.equ G_PLEN,     264
.equ G_SCORE,    272
.equ G_HTAB,     280
.equ G_HMASK,    288
.equ G_MAXTOK,   292
.equ G_TEMP,     296        // settings
.equ G_TOPP,     300
.equ G_STEPS,    304
.equ G_SEED,     312
.equ G_RNG,      320
.equ G_ROPE,     328        // cos, sin table for the current position
.equ G_RSQ,      336        // sqrt(head_size)
.equ G_MI,       344        // model information: model, size, arena, arena size
.equ G_HZ,       376        // counter frequency
.equ G_OBUF,     512        // output buffer, 512 bytes
.equ OBUF_SIZE,  512
.equ G_LINE,     1024       // input line, 512 bytes
.equ G_STRBUF,   1536       // tokenizer scratch, 256 bytes
.equ G_TOK,      1792       // prompt tokens, 1100 ints
.equ TOK_MAX,    1100
.equ G_SIZE,     6208

.section .bss
.balign 64
G:  .skip G_SIZE

// ------------------------------------------------------------------ entry
.section .text
.global _app_start
_app_start:
    ldr     x28, =G
    ldr     w0, =0x3f800000             // temperature 1.0
    str     w0, [x28, #G_TEMP]
    ldr     w0, =0x3f666666             // top-p 0.9
    str     w0, [x28, #G_TOPP]
    bl      llm_main
    mov     x0, #0
    bl      u_exit
1:  b       1b

// ================================================================= output
// flush: write the output buffer (one system call). Clobbers x0-x2, x8.
flush:
    ldr     x1, [x28, #G_OLEN]
    cbz     x1, 1f
    str     xzr, [x28, #G_OLEN]
    add     x0, x28, #G_OBUF
    b       u_write
1:  ret

// outc(w0 = byte). Clobbers x0-x2, x8.
outc:
    ldr     x1, [x28, #G_OLEN]
    cmp     x1, #OBUF_SIZE
    b.eq    2f
1:  add     x2, x28, #G_OBUF
    strb    w0, [x2, x1]
    add     x1, x1, #1
    str     x1, [x28, #G_OLEN]
    ret
2:  stp     x0, x30, [sp, #-16]!
    bl      flush
    ldp     x0, x30, [sp], #16
    mov     x1, #0
    b       1b

// outs(x0 = NUL-terminated string). Clobbers x0-x2, x8.
outs:
    stp     x19, x30, [sp, #-16]!
    mov     x19, x0
1:  ldrb    w0, [x19], #1
    cbz     w0, 2f
    bl      outc
    b       1b
2:  ldp     x19, x30, [sp], #16
    ret

// outu(x0 = unsigned 64-bit) in decimal. Clobbers x0-x6, x8.
outu:
    stp     x19, x30, [sp, #-48]!
    add     x19, sp, #48
    mov     x1, #10
1:  udiv    x2, x0, x1
    msub    x3, x2, x1, x0
    add     w3, w3, #'0'
    strb    w3, [x19, #-1]!
    mov     x0, x2
    cbnz    x0, 1b
out_back:                               // print [x19, sp+48), pop the frame
    ldrb    w0, [x19], #1
    bl      outc
    add     x1, sp, #48
    cmp     x19, x1
    b.ne    out_back
    ldp     x19, x30, [sp], #48
    ret

// outn(x0) in decimal with thousands separators. Clobbers x0-x6, x8.
outn:
    stp     x19, x30, [sp, #-48]!
    add     x19, sp, #48
    mov     x1, #10
    mov     x4, #0                      // digits so far
    mov     x5, #3
1:  cbz     x4, 2f
    udiv    x6, x4, x5
    msub    x6, x6, x5, x4
    cbnz    x6, 2f
    mov     w3, #','
    strb    w3, [x19, #-1]!
2:  udiv    x2, x0, x1
    msub    x3, x2, x1, x0
    add     w3, w3, #'0'
    strb    w3, [x19, #-1]!
    mov     x0, x2
    add     x4, x4, #1
    cbnz    x0, 1b
    b       out_back

// outf2(s0): two decimals, as llm.c outf2 (c = (u64)(f * 100 + 0.5), one FMA).
outf2:
    stp     x19, x30, [sp, #-32]!
    str     x20, [sp, #16]
    mov     x20, #0
    fcmp    s0, #0.0
    b.pl    1f
    fneg    s0, s0
    mov     x20, #1
1:  movz    w0, #0x42c8, lsl #16        // 100.0
    fmov    s1, w0
    fmov    s2, #0.5
    fmadd   s0, s0, s1, s2
    fcvtzu  x19, s0
    cbz     x20, 2f
    mov     w0, #'-'
    bl      outc
2:  mov     x1, #100
    udiv    x0, x19, x1
    bl      outu
    mov     w0, #'.'
    bl      outc
    mov     x1, #10
    udiv    x0, x19, x1
    udiv    x2, x0, x1
    msub    x0, x2, x1, x0
    add     w0, w0, #'0'
    bl      outc
    mov     x1, #10
    udiv    x2, x19, x1
    msub    x0, x2, x1, x19
    add     w0, w0, #'0'
    bl      outc
    ldr     x20, [sp, #16]
    ldp     x19, x30, [sp], #32
    ret

// ================================================================== small
// slen(x0) -> x0
slen:
    mov     x1, x0
1:  ldrb    w2, [x1]
    cbz     w2, 2f
    add     x1, x1, #1
    b       1b
2:  sub     x0, x1, x0
    ret

// streq(x0, x1) -> w0 = 1 if the strings are equal
streq:
1:  ldrb    w2, [x0], #1
    ldrb    w3, [x1], #1
    cmp     w2, w3
    b.ne    2f
    cbnz    w2, 1b
    mov     w0, #1
    ret
2:  mov     w0, #0
    ret

// ticks: x0 = counter, x1 = counter frequency (kernel reads CNTVCT/CNTFRQ)
ticks:
    mov     x8, #SYS_I2S_TICKS
    svc     #0
    ret

// alloc(x0 = bytes) -> x0, from the arena (zeroed by the kernel), 64-byte
// rounded, as llm.c alloc. Clobbers x0-x3, x8.
alloc:
    add     x0, x0, #63
    and     x0, x0, #~63
    ldr     x1, [x28, #G_AUSED]
    ldr     x2, [x28, #G_ACAP]
    add     x3, x1, x0
    cmp     x3, x2
    b.hi    9f
    str     x3, [x28, #G_AUSED]
    ldr     x0, [x28, #G_ARENA]
    add     x0, x0, x1
    ret
9:  ldr     x0, =s_nomem
    bl      outs
    bl      flush
    mov     x0, #3
    bl      u_exit

// =================================================================== math
// exp_(s0) -> s0, as llm.c exp_ (and the C build's rounding). Clobbers w9, s1-s7.
exp_:
    movz    w9, #0xc2ae, lsl #16        // -87
    fmov    s1, w9
    fcmp    s0, s1
    b.mi    8f
    movz    w9, #0x42b0, lsl #16        // 88
    fmov    s1, w9
    fcmp    s0, s1
    b.gt    9f
    movz    w9, #0xaa3b
    movk    w9, #0x3fb8, lsl #16        // 1.44269504
    fmov    s1, w9
    fmul    s1, s0, s1
    fmov    s2, #0.5
    fcmp    s0, #0.0
    b.mi    1f
    fadd    s1, s1, s2
    b       2f
1:  fsub    s1, s1, s2
2:  fcvtzs  w9, s1                      // k = (int)(x * log2(e) +- 0.5)
    scvtf   s1, w9
    add     w9, w9, #127
    lsl     w9, w9, #23
    fmov    s7, w9                      // 2^k
    movz    w9, #0x7200
    movk    w9, #0x3f31, lsl #16        // 0.693145751953125
    fmov    s3, w9
    fmsub   s0, s1, s3, s0              // x - k * ln2_hi
    movz    w9, #0xbe8e
    movk    w9, #0x35bf, lsl #16        // 1.428606765330187e-06
    fmov    s3, w9
    fmsub   s0, s1, s3, s0              // r = ... - k * ln2_lo
    movz    w9, #0x0b61
    movk    w9, #0x3ab6, lsl #16        // 1/720
    fmov    s3, w9
    movz    w9, #0x8889
    movk    w9, #0x3c08, lsl #16        // 1/120
    fmov    s4, w9
    fmadd   s3, s0, s3, s4
    movz    w9, #0xaaab
    movk    w9, #0x3d2a, lsl #16        // 1/24
    fmov    s4, w9
    fmadd   s3, s0, s3, s4
    movz    w9, #0xaaab
    movk    w9, #0x3e2a, lsl #16        // 1/6
    fmov    s4, w9
    fmadd   s3, s0, s3, s4
    fmadd   s3, s0, s3, s2              // + 1/2
    fmov    s4, #1.0
    fmadd   s3, s0, s3, s4
    fmadd   s0, s0, s3, s4
    fmul    s0, s0, s7
    ret
8:  fmov    s0, wzr
    ret
9:  movz    w9, #0x82b7                 // the C build's value for x > 88
    movk    w9, #0x7ef8, lsl #16
    fmov    s0, w9
    ret

// sincos_(s0 = x) -> s0 = sin x, s1 = cos x, as llm.c sincos_.
// Clobbers x9, s2-s7, s16-s23.
sincos_:
    movz    w9, #0x0fdb
    movk    w9, #0x40c9, lsl #16        // 2 pi
    fmov    s2, w9
    fdiv    s3, s0, s2
    fcvtzs  x9, s3
    scvtf   s3, x9
    fmsub   s0, s3, s2, s0              // x - n * 2pi
    movz    w9, #0x0fdb
    movk    w9, #0x4049, lsl #16        // pi
    fmov    s4, w9
    fneg    s5, s4                      // -pi
    fcmp    s0, s4
    b.le    1f
    fsub    s0, s0, s2                  // (the C build skips the next test here)
    b       2f
1:  fcmp    s0, s5
    b.pl    2f
    fadd    s0, s0, s2
2:  movz    w9, #0x0fdb
    movk    w9, #0x3fc9, lsl #16        // pi/2
    fmov    s6, w9
    fmov    s7, #1.0                    // sign
    fcmp    s0, s6
    b.le    3f
    fsub    s0, s4, s0
    fmov    s7, #-1.0
    b       4f
3:  fneg    s16, s6
    fcmp    s0, s16
    b.pl    4f
    fsub    s0, s5, s0
    fmov    s7, #-1.0
4:  fmul    s1, s0, s0                  // x2
    fmov    s17, #1.0
    // sin: x * (1 - x2/6 * (1 - x2/20 * (1 - x2/42 * (1 - x2/72 * (1 - x2/110)))))
    movz    w9, #0x42dc, lsl #16        // 110
    fmov    s18, w9
    fdiv    s18, s1, s18
    fsub    s18, s17, s18
    movz    w9, #0x4290, lsl #16        // 72
    fmov    s19, w9
    fdiv    s19, s1, s19
    fmsub   s18, s19, s18, s17
    movz    w9, #0x4228, lsl #16        // 42
    fmov    s19, w9
    fdiv    s19, s1, s19
    fmsub   s18, s19, s18, s17
    fmov    s19, #20.0
    fdiv    s19, s1, s19
    fmsub   s18, s19, s18, s17
    fmov    s19, #6.0
    fdiv    s19, s1, s19
    fmsub   s18, s19, s18, s17
    // cos: 1 - x2/2 * (1 - x2/12 * (1 - x2/30 * (1 - x2/56 * (1 - x2/90 * (1 - x2/132)))))
    movz    w9, #0x4304, lsl #16        // 132
    fmov    s20, w9
    fdiv    s20, s1, s20
    fsub    s20, s17, s20
    movz    w9, #0x42b4, lsl #16        // 90
    fmov    s21, w9
    fdiv    s21, s1, s21
    fmsub   s20, s21, s20, s17
    movz    w9, #0x4260, lsl #16        // 56
    fmov    s21, w9
    fdiv    s21, s1, s21
    fmsub   s20, s21, s20, s17
    fmov    s21, #30.0
    fdiv    s21, s1, s21
    fmsub   s20, s21, s20, s17
    fmov    s21, #12.0
    fdiv    s21, s1, s21
    fmsub   s20, s21, s20, s17
    fmov    s21, #0.5
    fmul    s21, s1, s21
    fmsub   s20, s21, s20, s17
    fmul    s0, s0, s18
    fmul    s1, s20, s7
    ret

// softmax(x0 = v, w1 = n) in place. Clobbers x9-x13, s0-s7, s16, s17.
softmax:
    mov     x13, x30
    sxtw    x11, w1
    ldr     s16, [x0]                   // max
    mov     x10, #1
1:  cmp     x10, x11
    b.ge    2f
    ldr     s0, [x0, x10, lsl #2]
    fcmp    s0, s16
    fcsel   s16, s0, s16, gt
    add     x10, x10, #1
    b       1b
2:  fmov    s17, wzr                    // sum
    mov     x10, #0
3:  cmp     x10, x11
    b.ge    4f
    ldr     s0, [x0, x10, lsl #2]
    fsub    s0, s0, s16
    bl      exp_
    str     s0, [x0, x10, lsl #2]
    fadd    s17, s17, s0
    add     x10, x10, #1
    b       3b
4:  mov     x10, #0
5:  cmp     x10, x11
    b.ge    6f
    ldr     s0, [x0, x10, lsl #2]
    fdiv    s0, s0, s17
    str     s0, [x0, x10, lsl #2]
    add     x10, x10, #1
    b       5b
6:  mov     x30, x13
    ret

// rmsnorm(x0 = out, x1 = in, x2 = weight, w3 = n), n a multiple of 4.
// Clobbers x1-x4, v0-v2.
rmsnorm:
    sxtw    x3, w3
    fmov    s1, wzr
    mov     x4, #0
1:  ldr     s0, [x1, x4, lsl #2]
    fmadd   s1, s0, s0, s1              // sum of squares, in order
    add     x4, x4, #1
    cmp     x4, x3
    b.lt    1b
    scvtf   s0, x3
    fdiv    s1, s1, s0
    movz    w4, #0xc5ac
    movk    w4, #0x3727, lsl #16        // 1e-5
    fmov    s2, w4
    fadd    s1, s1, s2
    fsqrt   s1, s1
    fmov    s2, #1.0
    fdiv    s2, s2, s1
2:  ldr     q0, [x1], #16
    ldr     q1, [x2], #16
    fmul    v0.4s, v0.4s, v2.s[0]       // w * (ss * x), each lane as llm.c
    fmul    v0.4s, v0.4s, v1.4s
    str     q0, [x0], #16
    subs    x3, x3, #4
    b.ne    2b
    ret

// vadd(x0 = dst, x1 = src, x2 = n): dst += src, n a multiple of 4. Clobbers x0-x2, v0, v1.
vadd:
1:  ldr     q0, [x0]
    ldr     q1, [x1], #16
    fadd    v0.4s, v0.4s, v1.4s
    str     q0, [x0], #16
    subs    x2, x2, #4
    b.ne    1b
    ret

// matmul(x0 = out, x1 = in, x2 = W, w3 = n, w4 = d): out = W (d,n) @ in (n,).
// n is a multiple of 4 (checked at load). Four rows at a time; every row adds
// its products exactly as llm.c: lanes of 8-element blocks in two
// accumulators (first and second half), a 4-element tail into the first,
// then a0 + a1 and the lane sum (l0 + l1) + (l2 + l3).
// Clobbers x0-x13, v0-v7, v16-v25.
matmul:
    sxtw    x3, w3
    sxtw    x4, w4
    lsl     x5, x3, #2                  // row length in bytes
    lsr     x6, x3, #3                  // 8-element blocks
    and     x7, x3, #4                  // 4-element tail?
1:  cmp     x4, #4
    b.lt    5f
    add     x9, x2, x5
    add     x10, x9, x5
    add     x11, x10, x5
    movi    v16.4s, #0
    movi    v17.4s, #0
    movi    v18.4s, #0
    movi    v19.4s, #0
    movi    v20.4s, #0
    movi    v21.4s, #0
    movi    v22.4s, #0
    movi    v23.4s, #0
    mov     x12, x1
    mov     x13, x6
    cbz     x13, 3f
2:  ldp     q0, q1, [x12], #32
    ldp     q2, q3, [x2], #32
    ldp     q4, q5, [x9], #32
    ldp     q6, q7, [x10], #32
    ldp     q24, q25, [x11], #32
    fmla    v16.4s, v2.4s, v0.4s
    fmla    v20.4s, v3.4s, v1.4s
    fmla    v17.4s, v4.4s, v0.4s
    fmla    v21.4s, v5.4s, v1.4s
    fmla    v18.4s, v6.4s, v0.4s
    fmla    v22.4s, v7.4s, v1.4s
    fmla    v19.4s, v24.4s, v0.4s
    fmla    v23.4s, v25.4s, v1.4s
    subs    x13, x13, #1
    b.ne    2b
3:  cbz     x7, 4f
    ldr     q0, [x12]
    ldr     q2, [x2], #16
    ldr     q4, [x9], #16
    ldr     q6, [x10], #16
    ldr     q24, [x11], #16
    fmla    v16.4s, v2.4s, v0.4s
    fmla    v17.4s, v4.4s, v0.4s
    fmla    v18.4s, v6.4s, v0.4s
    fmla    v19.4s, v24.4s, v0.4s
4:  fadd    v16.4s, v16.4s, v20.4s
    fadd    v17.4s, v17.4s, v21.4s
    fadd    v18.4s, v18.4s, v22.4s
    fadd    v19.4s, v19.4s, v23.4s
    faddp   v16.4s, v16.4s, v17.4s
    faddp   v18.4s, v18.4s, v19.4s
    faddp   v16.4s, v16.4s, v18.4s      // [row0, row1, row2, row3]
    str     q16, [x0], #16
    mov     x2, x11                     // x11 now points at row 4
    sub     x4, x4, #4
    b       1b
5:  cbz     x4, 9f                      // last 1-3 rows, one at a time
    movi    v16.4s, #0
    movi    v20.4s, #0
    mov     x12, x1
    mov     x13, x6
    cbz     x13, 7f
6:  ldp     q0, q1, [x12], #32
    ldp     q2, q3, [x2], #32
    fmla    v16.4s, v2.4s, v0.4s
    fmla    v20.4s, v3.4s, v1.4s
    subs    x13, x13, #1
    b.ne    6b
7:  cbz     x7, 8f
    ldr     q0, [x12]
    ldr     q2, [x2], #16
    fmla    v16.4s, v2.4s, v0.4s
8:  fadd    v16.4s, v16.4s, v20.4s
    faddp   v16.4s, v16.4s, v16.4s
    faddp   v16.4s, v16.4s, v16.4s
    str     s16, [x0], #4
    sub     x4, x4, #1
    b       5b
9:  ret

// ============================================================= transformer
// rope_table(w0 = pos): cos and sin for every pair of a head at this
// position, as llm.c computes them (freq = exp_(-ln(10000) * hdm / head_size)).
rope_table:
    mov     x15, x30
    scvtf   s24, w0                     // pos
    ldr     w10, [x28, #G_HS]
    scvtf   s25, w10
    movz    w9, #0x5d8e
    movk    w9, #0xc113, lsl #16        // -log_(10000.0f) as the C build has it
    fmov    s26, w9
    ldr     x11, [x28, #G_ROPE]
    mov     w12, #0                     // hdm = 0, 2, 4, ...
1:  cmp     w12, w10
    b.ge    9f
    scvtf   s0, w12
    fmul    s0, s0, s26
    fdiv    s0, s0, s25
    bl      exp_
    fmul    s0, s0, s24
    bl      sincos_
    stp     s1, s0, [x11], #8           // cos, sin
    add     w12, w12, #2
    b       1b
9:  mov     x30, x15
    ret

// rope_apply(x0 = q, x1 = k): rotate q (dim) and k (kv_dim) in pairs.
rope_apply:
    ldr     w2, [x28, #G_DIM]
    ldr     w3, [x28, #G_KVD]
    ldr     w4, [x28, #G_HS]
    ldr     x5, [x28, #G_ROPE]
    mov     w6, #0                      // i
    mov     w7, #0                      // i % head_size
1:  cmp     w6, w2
    b.ge    9f
    add     x8, x5, w7, uxtw #2         // entry hdm/2, 8 bytes each
    ldp     s0, s1, [x8]                // cos, sin
    add     x9, x0, w6, uxtw #2
    ldp     s2, s3, [x9]                // a, b
    fmul    s4, s3, s1
    fmul    s5, s3, s0
    fnmsub  s4, s2, s0, s4              // a*cos - b*sin
    fmadd   s5, s2, s1, s5              // a*sin + b*cos
    stp     s4, s5, [x9]
    cmp     w6, w3
    b.ge    2f
    add     x9, x1, w6, uxtw #2
    ldp     s2, s3, [x9]
    fmul    s4, s3, s1
    fmul    s5, s3, s0
    fnmsub  s4, s2, s0, s4
    fmadd   s5, s2, s1, s5
    stp     s4, s5, [x9]
2:  add     w6, w6, #2
    add     w7, w7, #2
    cmp     w7, w4
    csel    w7, wzr, w7, eq
    b       1b
9:  ret

// attend(x0 = pos, x1 = loff): multi-head attention of one layer into xb.
attend:
    stp     x29, x30, [sp, #-96]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    str     x27, [sp, #80]
    str     d8, [sp, #88]
    mov     x19, x0
    mov     x20, x1
    ldrsw   x21, [x28, #G_HS]
    ldrsw   x22, [x28, #G_KVD]
    lsl     x22, x22, #2                // bytes from one position to the next
    ldrsw   x23, [x28, #G_SEQ]
    ldr     s8, [x28, #G_RSQ]
    mov     x24, #0                     // head
1:  ldrsw   x9, [x28, #G_NH]
    cmp     x24, x9
    b.ge    9f
    ldr     x25, [x28, #G_Q]
    mul     x9, x24, x21
    add     x25, x25, x9, lsl #2        // q of this head
    ldr     x26, [x28, #G_ATT]
    mul     x9, x24, x23
    add     x26, x26, x9, lsl #2        // scores of this head
    ldrsw   x9, [x28, #G_KVMUL]
    sdiv    x10, x24, x9
    madd    x27, x10, x21, x20          // loff + (h / kv_mul) * head_size
    ldr     x11, [x28, #G_KC]
    add     x11, x11, x27, lsl #2
    mov     x12, #0                     // t
2:  cmp     x12, x19
    b.gt    4f
    fmov    s0, wzr
    mov     x13, #0
3:  ldr     s1, [x25, x13, lsl #2]
    ldr     s2, [x11, x13, lsl #2]
    fmadd   s0, s1, s2, s0
    add     x13, x13, #1
    cmp     x13, x21
    b.lt    3b
    fdiv    s0, s0, s8
    str     s0, [x26, x12, lsl #2]
    add     x11, x11, x22
    add     x12, x12, #1
    b       2b
4:  mov     x0, x26
    add     w1, w19, #1
    bl      softmax
    ldr     x9, [x28, #G_XB]
    mul     x10, x24, x21
    add     x9, x9, x10, lsl #2         // output of this head
    mov     x13, #0
5:  str     wzr, [x9, x13, lsl #2]
    add     x13, x13, #1
    cmp     x13, x21
    b.lt    5b
    ldr     x11, [x28, #G_VC]
    add     x11, x11, x27, lsl #2
    and     x14, x21, #~3
    mov     x12, #0                     // t
6:  cmp     x12, x19
    b.gt    8f
    ldr     s0, [x26, x12, lsl #2]      // weight of position t
    mov     x13, #0
7:  cmp     x13, x14
    b.ge    71f
    add     x15, x11, x13, lsl #2
    ldr     q1, [x15]
    add     x15, x9, x13, lsl #2
    ldr     q2, [x15]
    fmla    v2.4s, v1.4s, v0.s[0]       // o[i] += a * v[i], each lane as llm.c
    str     q2, [x15]
    add     x13, x13, #4
    b       7b
71: cmp     x13, x21
    b.ge    72f
    ldr     s1, [x11, x13, lsl #2]
    ldr     s2, [x9, x13, lsl #2]
    fmadd   s2, s0, s1, s2
    str     s2, [x9, x13, lsl #2]
    add     x13, x13, #1
    b       71b
72: add     x11, x11, x22
    add     x12, x12, #1
    b       6b
8:  add     x24, x24, #1
    b       1b
9:  ldr     x27, [sp, #80]
    ldr     d8, [sp, #88]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

// swiglu: hb[i] = silu(hb[i]) * hb2[i]
swiglu:
    mov     x13, x30
    ldr     x10, [x28, #G_HB]
    ldr     x11, [x28, #G_HB2]
    ldrsw   x12, [x28, #G_HID]
    fmov    s16, #1.0
1:  ldr     s17, [x10]
    fneg    s0, s17
    bl      exp_
    fadd    s0, s0, s16
    fdiv    s0, s16, s0
    fmul    s17, s17, s0
    ldr     s0, [x11], #4
    fmul    s0, s0, s17
    str     s0, [x10], #4
    subs    x12, x12, #1
    b.ne    1b
    mov     x30, x13
    ret

// forward(w0 = token, w1 = pos) -> x0 = logits
forward:
    stp     x29, x30, [sp, #-96]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    str     x27, [sp, #80]
    sxtw    x19, w1
    ldrsw   x27, [x28, #G_DIM]
    ldr     x1, [x28, #G_EMB]           // x = embedding row of the token
    sxtw    x0, w0
    mul     x0, x0, x27
    add     x1, x1, x0, lsl #2
    ldr     x0, [x28, #G_X]
    mov     x2, x27
1:  ldr     q0, [x1], #16
    str     q0, [x0], #16
    subs    x2, x2, #4
    b.ne    1b
    mov     w0, w19
    bl      rope_table
    mul     x24, x27, x27               // dim * dim
    ldrsw   x9, [x28, #G_KVD]
    mul     x25, x27, x9                // dim * kv_dim
    ldrsw   x9, [x28, #G_HID]
    mul     x26, x27, x9                // dim * hidden_dim
    mov     x20, #0                     // layer
2:  ldrsw   x9, [x28, #G_NL]
    cmp     x20, x9
    b.ge    3f
    ldr     x0, [x28, #G_XB]
    ldr     x1, [x28, #G_X]
    ldr     x2, [x28, #G_RMS_ATT]
    mul     x9, x20, x27
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    bl      rmsnorm
    ldrsw   x9, [x28, #G_SEQ]
    ldrsw   x10, [x28, #G_KVD]
    mul     x21, x20, x9
    mul     x21, x21, x10               // loff = l * seq_len * kv_dim
    madd    x11, x19, x10, x21
    ldr     x22, [x28, #G_KC]
    add     x22, x22, x11, lsl #2       // k at this position
    ldr     x23, [x28, #G_VC]
    add     x23, x23, x11, lsl #2       // v at this position
    ldr     x0, [x28, #G_Q]
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_WQ]
    mul     x9, x20, x24
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    mov     w4, w27
    bl      matmul
    mov     x0, x22
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_WK]
    mul     x9, x20, x25
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    ldr     w4, [x28, #G_KVD]
    bl      matmul
    mov     x0, x23
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_WV]
    mul     x9, x20, x25
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    ldr     w4, [x28, #G_KVD]
    bl      matmul
    ldr     x0, [x28, #G_Q]
    mov     x1, x22
    bl      rope_apply
    mov     x0, x19
    mov     x1, x21
    bl      attend
    ldr     x0, [x28, #G_XB2]
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_WO]
    mul     x9, x20, x24
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    mov     w4, w27
    bl      matmul
    ldr     x0, [x28, #G_X]
    ldr     x1, [x28, #G_XB2]
    mov     x2, x27
    bl      vadd
    ldr     x0, [x28, #G_XB]
    ldr     x1, [x28, #G_X]
    ldr     x2, [x28, #G_RMS_FFN]
    mul     x9, x20, x27
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    bl      rmsnorm
    ldr     x0, [x28, #G_HB]
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_W1]
    mul     x9, x20, x26
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    ldr     w4, [x28, #G_HID]
    bl      matmul
    ldr     x0, [x28, #G_HB2]
    ldr     x1, [x28, #G_XB]
    ldr     x2, [x28, #G_W3]
    mul     x9, x20, x26
    add     x2, x2, x9, lsl #2
    mov     w3, w27
    ldr     w4, [x28, #G_HID]
    bl      matmul
    bl      swiglu
    ldr     x0, [x28, #G_XB]
    ldr     x1, [x28, #G_HB]
    ldr     x2, [x28, #G_W2]
    mul     x9, x20, x26
    add     x2, x2, x9, lsl #2
    ldr     w3, [x28, #G_HID]
    mov     w4, w27
    bl      matmul
    ldr     x0, [x28, #G_X]
    ldr     x1, [x28, #G_XB]
    mov     x2, x27
    bl      vadd
    add     x20, x20, #1
    b       2b
3:  ldr     x0, [x28, #G_X]
    mov     x1, x0
    ldr     x2, [x28, #G_RMS_FIN]
    mov     w3, w27
    bl      rmsnorm
    ldr     x0, [x28, #G_LOGITS]
    ldr     x1, [x28, #G_X]
    ldr     x2, [x28, #G_WCLS]
    mov     w3, w27
    ldr     w4, [x28, #G_VOC]
    bl      matmul
    ldr     x0, [x28, #G_LOGITS]
    ldr     x27, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

// ============================================================== tokenizer
// fnv(x0 = s, w1 = n) -> w0 = FNV-1a hash. Clobbers w2-w5.
fnv:
    movz    w2, #0x9dc5
    movk    w2, #0x811c, lsl #16        // 2166136261
    movz    w3, #0x0193
    movk    w3, #0x0100, lsl #16        // 16777619
    mov     w4, #0
1:  cmp     w4, w1
    b.ge    2f
    ldrb    w5, [x0, w4, uxtw]
    eor     w2, w2, w5
    mul     w2, w2, w3
    add     w4, w4, #1
    b       1b
2:  mov     w0, w2
    ret

// lookup(x0 = s, w1 = n) -> w0 = token id or -1. Clobbers x0-x7, x9-x14.
lookup:
    mov     x14, x30
    mov     x13, x0
    bl      fnv
    mov     x30, x14
    ldr     w6, [x28, #G_HMASK]
    and     w2, w0, w6
    ldr     x7, [x28, #G_HTAB]
    ldr     x9, [x28, #G_PLEN]
    ldr     x10, [x28, #G_PIECE]
1:  ldr     w5, [x7, w2, uxtw #2]
    tbnz    w5, #31, 8f
    ldr     w11, [x9, w5, uxtw #2]
    cmp     w11, w1
    b.ne    6f
    ldr     x12, [x10, w5, uxtw #3]
    mov     w4, #0
2:  cmp     w4, w1
    b.ge    7f
    ldrb    w11, [x12, w4, uxtw]
    ldrb    w3, [x13, w4, uxtw]
    cmp     w11, w3
    b.ne    6f
    add     w4, w4, #1
    b       2b
7:  mov     w0, w5
    ret
6:  add     w2, w2, #1
    and     w2, w2, w6
    b       1b
8:  mov     w0, #-1
    ret

// tok_load(x0 = tokenizer.bin bytes, x1 = size) -> w0 = 1 if usable
tok_load:
    stp     x29, x30, [sp, #-64]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    add     x19, x0, x1                 // end
    mov     x20, x0                     // t
    cmp     x1, #4
    b.lo    90f
    ldr     w0, [x20], #4
    str     w0, [x28, #G_MAXTOK]
    cmp     w0, #1
    b.lt    90f
    cmp     w0, #64
    b.gt    90f
    ldrsw   x21, [x28, #G_VOC]
    lsl     x0, x21, #3
    bl      alloc
    str     x0, [x28, #G_PIECE]
    lsl     x0, x21, #2
    bl      alloc
    str     x0, [x28, #G_PLEN]
    lsl     x0, x21, #2
    bl      alloc
    str     x0, [x28, #G_SCORE]
    ldr     x22, [x28, #G_PIECE]
    ldr     x23, [x28, #G_PLEN]
    ldr     x24, [x28, #G_SCORE]
    ldr     w5, [x28, #G_MAXTOK]
    mov     x1, #0
1:  cmp     x1, x21
    b.ge    2f
    add     x2, x20, #8
    cmp     x2, x19
    b.hi    90f
    ldr     w3, [x20]                   // score
    str     w3, [x24, x1, lsl #2]
    ldr     w4, [x20, #4]               // length
    mov     x20, x2
    tbnz    w4, #31, 90f
    cmp     w4, w5
    b.gt    90f
    add     x6, x20, w4, sxtw
    cmp     x6, x19
    b.hi    90f
    str     x20, [x22, x1, lsl #3]
    str     w4, [x23, x1, lsl #2]
    mov     x20, x6
    add     x1, x1, #1
    b       1b
2:  lsl     w2, w21, #1                 // hash table: power of two >= 2 * vocab
    mov     w0, #1
3:  cmp     w0, w2
    b.hs    4f
    lsl     w0, w0, #1
    b       3b
4:  sub     w1, w0, #1
    str     w1, [x28, #G_HMASK]
    ubfiz   x0, x0, #2, #32
    bl      alloc
    str     x0, [x28, #G_HTAB]
    ldr     w1, [x28, #G_HMASK]
    mov     w2, #-1
5:  str     w2, [x0], #4
    subs    w1, w1, #1
    b.hs    5b
    mov     x24, #0                     // first occurrence of a piece wins
6:  cmp     x24, x21
    b.ge    8f
    ldr     x0, [x22, x24, lsl #3]
    ldr     w1, [x23, x24, lsl #2]
    bl      lookup
    tbz     w0, #31, 7f
    ldr     x0, [x22, x24, lsl #3]
    ldr     w1, [x23, x24, lsl #2]
    bl      fnv
    ldr     w6, [x28, #G_HMASK]
    ldr     x7, [x28, #G_HTAB]
    and     w2, w0, w6
61: ldr     w5, [x7, w2, uxtw #2]
    tbnz    w5, #31, 62f
    add     w2, w2, #1
    and     w2, w2, w6
    b       61b
62: str     w24, [x7, w2, uxtw #2]
7:  add     x24, x24, #1
    b       6b
8:  mov     w0, #1
    b       91f
90: mov     w0, #0
91: ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// encode(x0 = text) -> w0 = number of tokens in G_TOK (BOS first), as llm.c
encode:
    stp     x29, x30, [sp, #-80]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    mov     x19, x0
    add     x20, x28, #G_TOK
    mov     w0, #1
    str     w0, [x20]
    mov     w21, #1                     // n
    ldrb    w0, [x19]
    cbz     w0, 1f
    ldr     x0, =s_space
    mov     w1, #1
    bl      lookup
    tbnz    w0, #31, 1f
    str     w0, [x20, #4]
    mov     w21, #2
1:  add     x22, x28, #G_STRBUF
    mov     w23, #0                     // bytes of the current character
2:  ldrb    w0, [x19]
    cbz     w0, 10f
    and     w1, w0, #0xc0
    cmp     w1, #0x80
    csel    w23, wzr, w23, ne
    strb    w0, [x22, w23, uxtw]
    add     w23, w23, #1
    ldrb    w1, [x19, #1]
    and     w1, w1, #0xc0
    cmp     w1, #0x80
    b.ne    3f
    cmp     w23, #4
    b.lt    6f
3:  mov     x0, x22
    mov     w1, w23
    bl      lookup
    tbnz    w0, #31, 4f
    str     w0, [x20, w21, sxtw #2]
    add     w21, w21, #1
    b       5f
4:  mov     w2, #0                      // byte fallback: byte + 3
41: ldrb    w3, [x22, w2, uxtw]
    add     w3, w3, #3
    str     w3, [x20, w21, sxtw #2]
    add     w21, w21, #1
    add     w2, w2, #1
    cmp     w2, w23
    b.lt    41b
5:  mov     w23, #0
6:  add     x19, x19, #1
    b       2b
10: movz    w0, #0x02f9                 // merge the best-scoring pair until none
    movk    w0, #0xd015, lsl #16        // -1e10
    fmov    s16, w0                     // best
    mov     w25, #-1                    // best id
    mov     w26, #-1                    // best index
    mov     w24, #0                     // i
11: sub     w0, w21, #1
    cmp     w24, w0
    b.ge    13f
    ldr     x9, [x28, #G_PIECE]
    ldr     x10, [x28, #G_PLEN]
    ldrsw   x0, [x20, w24, sxtw #2]
    add     w1, w24, #1
    ldrsw   x1, [x20, w1, sxtw #2]
    ldr     x2, [x9, x0, lsl #3]
    ldr     w3, [x10, x0, lsl #2]       // a
    ldr     x4, [x9, x1, lsl #3]
    ldr     w5, [x10, x1, lsl #2]       // b
    mov     w6, #0
12: cmp     w6, w3
    b.ge    121f
    ldrb    w7, [x2, w6, uxtw]
    strb    w7, [x22, w6, uxtw]
    add     w6, w6, #1
    b       12b
121:mov     w6, #0
122:cmp     w6, w5
    b.ge    123f
    ldrb    w7, [x4, w6, uxtw]
    add     w8, w6, w3
    strb    w7, [x22, w8, uxtw]
    add     w6, w6, #1
    b       122b
123:mov     x0, x22
    add     w1, w3, w5
    bl      lookup
    tbnz    w0, #31, 124f
    ldr     x9, [x28, #G_SCORE]
    ldr     s0, [x9, w0, sxtw #2]
    fcmp    s0, s16
    b.le    124f
    fmov    s16, s0
    mov     w25, w0
    mov     w26, w24
124:add     w24, w24, #1
    b       11b
13: tbnz    w26, #31, 20f
    str     w25, [x20, w26, sxtw #2]
    add     w0, w26, #1
    sub     w2, w21, #1
14: cmp     w0, w2
    b.ge    15f
    add     w1, w0, #1
    ldr     w3, [x20, w1, sxtw #2]
    str     w3, [x20, w0, sxtw #2]
    mov     w0, w1
    b       14b
15: sub     w21, w21, #1
    b       10b
20: mov     w0, w21
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret

// hexv(w0 = char) -> w0 = 0-15 for 0-9 and A-F, else -1
hexv:
    sub     w1, w0, #'0'
    cmp     w1, #9
    b.ls    1f
    sub     w1, w0, #'A'
    cmp     w1, #5
    b.hi    2f
    add     w1, w1, #10
1:  mov     w0, w1
    ret
2:  mov     w0, #-1
    ret

// is_print(w0 = byte) -> w1 = 1 if 32..126 or 9..13 (w0 kept)
is_print:
    sub     w1, w0, #32
    cmp     w1, #94
    b.ls    1f
    sub     w1, w0, #9
    cmp     w1, #4
    b.ls    1f
    mov     w1, #0
    ret
1:  mov     w1, #1
    ret

// print_token(w0 = previous token, w1 = token), as llm.c decode + safe_printf
print_token:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    ldr     x2, [x28, #G_PIECE]
    ldr     x19, [x2, w1, sxtw #3]
    ldr     x2, [x28, #G_PLEN]
    ldr     w20, [x2, w1, sxtw #2]
    cmp     w0, #1                      // after BOS a leading space is dropped
    b.ne    1f
    cmp     w20, #0
    b.le    1f
    ldrb    w2, [x19]
    cmp     w2, #' '
    b.ne    1f
    add     x19, x19, #1
    sub     w20, w20, #1
1:  cmp     w20, #6                     // raw byte token <0xHH>
    b.ne    3f
    ldrb    w2, [x19]
    cmp     w2, #'<'
    b.ne    3f
    ldrb    w2, [x19, #1]
    cmp     w2, #'0'
    b.ne    3f
    ldrb    w2, [x19, #2]
    cmp     w2, #'x'
    b.ne    3f
    ldrb    w2, [x19, #5]
    cmp     w2, #'>'
    b.ne    3f
    ldrb    w0, [x19, #3]
    bl      hexv
    tbnz    w0, #31, 3f
    mov     w20, w0
    ldrb    w0, [x19, #4]
    bl      hexv
    tbnz    w0, #31, 31f
    add     w0, w0, w20, lsl #4
    bl      is_print
    cbz     w1, 9f
    bl      outc
    b       9f
31: mov     w20, #6                     // not a byte token after all
3:  cmp     w20, #1
    b.ne    5f
    ldrb    w0, [x19]
    bl      is_print
    cbz     w1, 9f
5:  cbz     w20, 9f
6:  ldrb    w0, [x19], #1
    bl      outc
    subs    w20, w20, #1
    b.gt    6b
9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ================================================================ sampler
// sift(x0 = a, w1 = i, w2 = n): min-heap on prob (8-byte prob, index pairs)
sift:
1:  lsl     w3, w1, #1
    add     w3, w3, #1                  // c
    cmp     w3, w2
    b.ge    9f
    add     w4, w3, #1
    cmp     w4, w2
    b.ge    2f
    add     x7, x0, w4, sxtw #3
    ldr     s0, [x7]
    add     x7, x0, w3, sxtw #3
    ldr     s1, [x7]
    fcmp    s0, s1
    csel    w3, w4, w3, mi
2:  add     x7, x0, w1, sxtw #3
    ldr     s0, [x7]
    add     x7, x0, w3, sxtw #3
    ldr     s1, [x7]
    fcmp    s0, s1
    b.ls    9f
    ldr     x5, [x0, w1, sxtw #3]
    ldr     x6, [x0, w3, sxtw #3]
    str     x6, [x0, w1, sxtw #3]
    str     x5, [x0, w3, sxtw #3]
    mov     w1, w3
    b       1b
9:  ret

// sample(x0 = logits) -> w0 = next token, as llm.c sample
sample:
    stp     x29, x30, [sp, #-64]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    mov     x19, x0
    ldrsw   x20, [x28, #G_VOC]
    ldr     s0, [x28, #G_TEMP]
    fcmp    s0, #0.0
    b.ne    2f
    mov     x0, #0                      // temperature 0: argmax
    ldr     s1, [x19]
    mov     x2, #1
1:  cmp     x2, x20
    b.ge    90f
    ldr     s2, [x19, x2, lsl #2]
    fcmp    s2, s1
    fcsel   s1, s2, s1, gt
    csel    x0, x2, x0, gt
    add     x2, x2, #1
    b       1b
2:  mov     x2, #0
21: ldr     s1, [x19, x2, lsl #2]
    fdiv    s1, s1, s0
    str     s1, [x19, x2, lsl #2]
    add     x2, x2, #1
    cmp     x2, x20
    b.lt    21b
    mov     x0, x19
    mov     w1, w20
    bl      softmax
    ldr     x1, [x28, #G_RNG]           // xorshift, as llm.c random_u32
    eor     x1, x1, x1, lsr #12
    eor     x1, x1, x1, lsl #25
    eor     x1, x1, x1, lsr #27
    str     x1, [x28, #G_RNG]
    ldr     x2, =0x2545F4914F6CDD1D
    mul     x1, x1, x2
    lsr     x1, x1, #40                 // (u32)(x >> 32) >> 8
    scvtf   s18, w1, #24                // coin = that / 2^24
    ldr     s19, [x28, #G_TOPP]
    fcmp    s19, #0.0
    b.ls    3f
    fmov    s1, #1.0
    fcmp    s19, s1
    b.ge    3f
    b       4f
3:  fmov    s2, wzr                     // plain sampling over all tokens
    mov     x0, #0
31: cmp     x0, x20
    b.ge    32f
    ldr     s1, [x19, x0, lsl #2]
    fadd    s2, s2, s1
    fcmp    s18, s2
    b.mi    90f
    add     x0, x0, #1
    b       31b
32: sub     x0, x20, #1
    b       90f
4:  fmov    s1, #1.0                    // top-p
    fsub    s1, s1, s19
    sub     w2, w20, #1
    scvtf   s2, w2
    fdiv    s20, s1, s2                 // cutoff
    ldr     x21, [x28, #G_PROBIDX]
    mov     x2, #0
    mov     w22, #0                     // n0
41: cmp     x2, x20
    b.ge    42f
    ldr     s1, [x19, x2, lsl #2]
    fcmp    s1, s20
    b.lt    411f
    add     x3, x21, w22, uxtw #3
    str     s1, [x3]
    str     w2, [x3, #4]
    add     w22, w22, #1
411:add     x2, x2, #1
    b       41b
42: lsr     w23, w22, #1                // heap sort, descending
    sub     w23, w23, #1
43: tbnz    w23, #31, 44f
    mov     x0, x21
    mov     w1, w23
    mov     w2, w22
    bl      sift
    sub     w23, w23, #1
    b       43b
44: sub     w23, w22, #1
45: cmp     w23, #0
    b.le    46f
    ldr     x3, [x21]
    ldr     x4, [x21, w23, uxtw #3]
    str     x4, [x21]
    str     x3, [x21, w23, uxtw #3]
    mov     x0, x21
    mov     w1, #0
    mov     w2, w23
    bl      sift
    sub     w23, w23, #1
    b       45b
46: fmov    s0, wzr                     // cumulative probability
    sub     w3, w22, #1                 // last
    mov     w2, #0
47: cmp     w2, w22
    b.ge    48f
    add     x4, x21, w2, uxtw #3
    ldr     s1, [x4]
    fadd    s0, s0, s1
    fcmp    s19, s0
    b.mi    471f
    add     w2, w2, #1
    b       47b
471:mov     w3, w2
48: fmul    s1, s18, s0                 // r = coin * cum
    fmov    s2, wzr
    mov     w2, #0
49: cmp     w2, w3
    b.gt    491f
    add     x4, x21, w2, uxtw #3
    ldr     s4, [x4]
    fadd    s2, s2, s4
    fcmp    s1, s2
    b.mi    492f
    add     w2, w2, #1
    b       49b
492:add     x4, x21, w2, uxtw #3
    ldr     w0, [x4, #4]
    b       90f
491:add     x4, x21, w3, sxtw #3
    ldr     w0, [x4, #4]
90: ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// ================================================================ loading
// load() -> x0 = 0, or an error message. As llm.c load.
load:
    stp     x29, x30, [sp, #-96]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, xzr, [sp, #80]
    ldr     x19, [x28, #G_MI]           // model file
    ldp     x20, x21, [x19, #16]        // checkpoint offset, size
    ldp     x22, x23, [x19, #32]        // tokenizer offset, size
    ldr     x0, =s_e_small
    cmp     x21, #28
    b.lo    99f
    add     x0, x19, x20
    mov     x1, #0
1:  ldr     w2, [x0, x1, lsl #2]
    add     x3, x28, #G_DIM
    str     w2, [x3, x1, lsl #2]
    add     x1, x1, #1
    cmp     x1, #7
    b.lt    1b
    mov     w24, #1                     // classifier shared with the embedding?
    ldr     w0, [x28, #G_VOC]
    cmp     w0, #0
    b.gt    2f
    mov     w24, #0
    neg     w0, w0
    str     w0, [x28, #G_VOC]
2:  ldr     x0, =s_e_shape
    ldr     w1, [x28, #G_DIM]
    cmp     w1, #0
    b.le    99f
    cmp     w1, #2, lsl #12             // 8192
    b.gt    99f
    ldr     w2, [x28, #G_NH]
    cmp     w2, #0
    b.le    99f
    sdiv    w3, w1, w2
    msub    w3, w3, w2, w1
    cbnz    w3, 99f
    ldr     w4, [x28, #G_NKV]
    cmp     w4, #0
    b.le    99f
    sdiv    w3, w2, w4
    msub    w3, w3, w4, w2
    cbnz    w3, 99f
    ldr     w5, [x28, #G_HID]
    cmp     w5, #0
    b.le    99f
    cmp     w5, #8, lsl #12             // 32768
    b.gt    99f
    ldr     w6, [x28, #G_NL]
    cmp     w6, #0
    b.le    99f
    cmp     w6, #64
    b.gt    99f
    ldr     w7, [x28, #G_VOC]
    cmp     w7, #260
    b.lt    99f
    cmp     w7, #16, lsl #12            // 65536
    b.gt    99f
    ldr     w8, [x28, #G_SEQ]
    cmp     w8, #0
    b.le    99f
    cmp     w8, #1, lsl #12             // 4096
    b.gt    99f
    tst     w1, #3
    b.ne    99f
    tst     w5, #3
    b.ne    99f
    sdiv    w9, w1, w2                  // head_size
    str     w9, [x28, #G_HS]
    mul     w10, w1, w4
    sdiv    w10, w10, w2                // kv_dim
    str     w10, [x28, #G_KVD]
    sdiv    w11, w2, w4                 // kv_mul
    str     w11, [x28, #G_KVMUL]
    tst     w9, #1
    b.ne    99f
    // weights needed (floats), as llm.c
    sxtw    x1, w1                      // dim
    sxtw    x5, w5                      // hidden
    sxtw    x6, w6                      // layers
    sxtw    x7, w7                      // vocab
    sxtw    x8, w8                      // seq
    sxtw    x9, w9                      // head size
    sxtw    x10, w10                    // kv dim
    mul     x12, x7, x1                 // vocab*dim
    mul     x13, x6, x1                 // L*dim
    mul     x14, x13, x1                // L*dim*dim
    mul     x15, x13, x10               // L*dim*kvd
    mul     x16, x13, x5                // L*dim*hd
    add     x17, x12, x13
    add     x17, x17, x14
    add     x17, x17, x15, lsl #1
    add     x17, x17, x14
    add     x17, x17, x13
    add     x17, x17, x16
    add     x17, x17, x16, lsl #1
    add     x17, x17, x1
    madd    x17, x8, x9, x17
    cbnz    w24, 3f
    add     x17, x17, x12
3:  lsl     x17, x17, #2
    add     x17, x17, #28
    ldr     x0, =s_e_short
    cmp     x17, x21
    b.hi    99f
    add     x2, x19, x20
    add     x2, x2, #28                 // first weight
    str     x2, [x28, #G_EMB]
    add     x2, x2, x12, lsl #2
    str     x2, [x28, #G_RMS_ATT]
    add     x2, x2, x13, lsl #2
    str     x2, [x28, #G_WQ]
    add     x2, x2, x14, lsl #2
    str     x2, [x28, #G_WK]
    add     x2, x2, x15, lsl #2
    str     x2, [x28, #G_WV]
    add     x2, x2, x15, lsl #2
    str     x2, [x28, #G_WO]
    add     x2, x2, x14, lsl #2
    str     x2, [x28, #G_RMS_FFN]
    add     x2, x2, x13, lsl #2
    str     x2, [x28, #G_W1]
    add     x2, x2, x16, lsl #2
    str     x2, [x28, #G_W2]
    add     x2, x2, x16, lsl #2
    str     x2, [x28, #G_W3]
    add     x2, x2, x16, lsl #2
    str     x2, [x28, #G_RMS_FIN]
    add     x2, x2, x1, lsl #2
    mul     x3, x8, x9
    add     x2, x2, x3, lsl #2          // (skip the unused RoPE tables)
    ldr     x3, [x28, #G_EMB]
    cmp     w24, #0
    csel    x2, x3, x2, ne
    str     x2, [x28, #G_WCLS]
    // working memory, in llm.c's order
    mov     x25, x1                     // dim
    mov     x26, x5                     // hidden
    mov     x27, x6                     // layers
    lsl     x0, x25, #2
    bl      alloc
    str     x0, [x28, #G_X]
    lsl     x0, x25, #2
    bl      alloc
    str     x0, [x28, #G_XB]
    lsl     x0, x25, #2
    bl      alloc
    str     x0, [x28, #G_XB2]
    lsl     x0, x26, #2
    bl      alloc
    str     x0, [x28, #G_HB]
    lsl     x0, x26, #2
    bl      alloc
    str     x0, [x28, #G_HB2]
    lsl     x0, x25, #2
    bl      alloc
    str     x0, [x28, #G_Q]
    ldrsw   x1, [x28, #G_SEQ]
    ldrsw   x2, [x28, #G_KVD]
    mul     x26, x27, x1
    mul     x26, x26, x2
    lsl     x26, x26, #2                // L * seq * kv_dim * 4
    mov     x0, x26
    bl      alloc
    str     x0, [x28, #G_KC]
    mov     x0, x26
    bl      alloc
    str     x0, [x28, #G_VC]
    ldrsw   x1, [x28, #G_NH]
    ldrsw   x2, [x28, #G_SEQ]
    mul     x0, x1, x2
    lsl     x0, x0, #2
    bl      alloc
    str     x0, [x28, #G_ATT]
    ldrsw   x1, [x28, #G_VOC]
    lsl     x0, x1, #2
    bl      alloc
    str     x0, [x28, #G_LOGITS]
    ldrsw   x1, [x28, #G_VOC]
    lsl     x0, x1, #3
    bl      alloc
    str     x0, [x28, #G_PROBIDX]
    add     x0, x19, x22
    mov     x1, x23
    bl      tok_load
    mov     w1, w0
    ldr     x0, =s_e_tok
    cbz     w1, 99f
    ldrsw   x0, [x28, #G_HS]            // this engine only: the RoPE table
    lsl     x0, x0, #2
    bl      alloc
    str     x0, [x28, #G_ROPE]
    ldr     s0, [x28, #G_HS]
    scvtf   s0, s0
    fsqrt   s0, s0
    str     s0, [x28, #G_RSQ]
    mov     x0, #0
99: ldp     x27, xzr, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

// ================================================================ console
// rdline() -> w0 = length of the line in G_LINE (no newline), or -1
rdline:
    stp     x19, x30, [sp, #-16]!
    add     x19, x28, #G_LINE
    mov     x0, x19
    mov     x1, #511
    bl      u_read
    cmp     x0, #0
    b.le    9f
    sub     x1, x0, #1
    ldrb    w2, [x19, x1]
    cmp     w2, #'\n'
    csel    x0, x1, x0, eq
    strb    wzr, [x19, x0]
    ldp     x19, x30, [sp], #16
    ret
9:  mov     w0, #-1
    ldp     x19, x30, [sp], #16
    ret

// parse_num(x0 = text) -> w0 = 1 if a number was read, s0 = value.
// Digits with an optional fraction, as llm.c parse_num (same FMAs).
parse_num:
1:  ldrb    w1, [x0]
    cmp     w1, #' '
    b.ne    2f
    add     x0, x0, #1
    b       1b
2:  fmov    s0, wzr                     // value
    fmov    s1, wzr                     // scale
    mov     w2, #0                      // any digit
    movz    w3, #0xcccd
    movk    w3, #0x3dcc, lsl #16        // 0.1
    fmov    s3, w3
    fmov    s4, #10.0
3:  ldrb    w1, [x0]
    cbz     w1, 8f
    sub     w3, w1, #'0'
    cmp     w3, #9
    b.hi    5f
    mov     w2, #1
    scvtf   s5, w3
    fcmp    s1, #0.0
    b.eq    4f
    fmadd   s0, s5, s1, s0              // value += digit * scale
    fmul    s1, s1, s3
    b       7f
4:  fmadd   s0, s0, s4, s5              // value = value * 10 + digit
    b       7f
5:  cmp     w1, #'.'
    b.ne    6f
    fcmp    s1, #0.0
    b.ne    9f
    fmov    s1, s3
    b       7f
6:  cmp     w1, #' '
    b.eq    8f
9:  mov     w0, #0
    ret
7:  add     x0, x0, #1
    b       3b
8:  mov     w0, w2
    ret

show_settings:
    stp     x29, x30, [sp, #-16]!
    ldr     x0, =s_set1
    bl      outs
    ldr     s0, [x28, #G_TEMP]
    bl      outf2
    ldr     x0, =s_set2
    bl      outs
    ldr     s0, [x28, #G_TOPP]
    bl      outf2
    ldr     x0, =s_set3
    bl      outs
    ldrsw   x0, [x28, #G_STEPS]
    bl      outu
    ldr     x0, =s_set4
    bl      outs
    ldr     x0, [x28, #G_SEED]
    cbz     x0, 1f
    bl      outu
    b       2f
1:  ldr     x0, =s_set5
    bl      outs
2:  ldr     x0, =s_nl
    bl      outs
    ldp     x29, x30, [sp], #16
    ret

help:
    stp     x29, x30, [sp, #-16]!
    ldr     x0, =s_help1
    bl      outs
    ldrsw   x0, [x28, #G_SEQ]
    bl      outu
    ldr     x0, =s_help2
    bl      outs
    ldp     x29, x30, [sp], #16
    ret

// generate(x0 = prompt): write one story and the summary line
generate:
    stp     x29, x30, [sp, #-96]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    str     x27, [sp, #80]
    mov     x19, x0
    bl      slen
    lsl     x0, x0, #1
    add     x0, x0, #3
    cmp     x0, #TOK_MAX
    b.ls    1f
    ldr     x0, =s_toolong
    bl      outs
    b       99f
1:  mov     x0, x19
    bl      encode
    mov     w20, w0                     // np
    ldr     w1, [x28, #G_STEPS]
    cmp     w20, w1
    b.le    2f
    ldr     x0, =s_longer
    bl      outs
    b       99f
2:  bl      ticks
    mov     x21, x0                     // s0
    str     x1, [x28, #G_HZ]
    ldr     x2, [x28, #G_SEED]
    orr     x3, x21, #1
    cmp     x2, #0
    csel    x2, x2, x3, ne
    str     x2, [x28, #G_RNG]
    add     x22, x28, #G_TOK
    ldr     w23, [x22]                  // token
    mov     w24, #0                     // pos
    mov     w25, #0                     // new tokens
    mov     x26, #0                     // t1
    ldr     w27, [x28, #G_STEPS]
3:  cmp     w24, w27
    b.ge    6f
    mov     w0, w23
    mov     w1, w24
    bl      forward
    sub     w2, w20, #1
    cmp     w24, w2
    b.ge    4f
    add     w3, w24, #1
    ldr     w19, [x22, w3, sxtw #2]     // still in the prompt
    b       5f
4:  bl      sample
    mov     w19, w0
5:  sub     w2, w20, #1
    cmp     w24, w2
    cinc    w25, w25, ge
    add     w24, w24, #1
    cmp     w19, #1
    b.eq    6f
    mov     w0, w23
    mov     w1, w19
    bl      print_token
    bl      flush                       // every token is a system call, so the 5 s limit never hits
    mov     w23, w19
    cbnz    x26, 3b
    bl      ticks
    mov     x26, x0
    b       3b
6:  bl      ticks
    mov     x27, x0                     // t2
    ldr     x0, =s_sum1
    bl      outs
    sxtw    x0, w24
    bl      outu
    ldr     x0, =s_sum2
    bl      outs
    sub     w0, w20, #1
    cmp     w0, w24
    csel    w0, w0, w24, lt
    sxtw    x0, w0
    bl      outu
    ldr     x0, =s_sum3
    bl      outs
    sxtw    x0, w25
    bl      outu
    ldr     x0, =s_sum4
    bl      outs
    sub     x0, x27, x21
    ucvtf   s0, x0
    ldr     x1, [x28, #G_HZ]
    ucvtf   s1, x1
    fdiv    s0, s0, s1
    bl      outf2
    ldr     x0, =s_sum5
    bl      outs
    cmp     w24, #1
    b.le    7f
    cmp     x27, x26
    b.ls    7f
    ldr     x0, =s_sum6
    bl      outs
    sub     w0, w24, #1
    scvtf   s0, w0
    ldr     x1, [x28, #G_HZ]
    ucvtf   s1, x1
    fmul    s0, s0, s1
    sub     x0, x27, x26
    ucvtf   s1, x0
    fdiv    s0, s0, s1
    bl      outf2
    ldr     x0, =s_sum7
    bl      outs
7:  ldr     x0, =s_nl
    bl      outs
    bl      flush
99: ldr     x27, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret

// llm_main: banner, model check, then the story prompt until /quit or end of input
llm_main:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    ldr     x0, =s_banner
    bl      outs
    mov     x8, #SYS_I2S_MODEL
    svc     #0
    add     x9, x28, #G_MI
    stp     x0, x1, [x9]
    stp     x2, x3, [x9, #16]
    cbnz    x0, 1f
    ldr     x0, =s_nomodel
    bl      outs
    bl      flush
    mov     x0, #2
    bl      u_exit
1:  str     x2, [x28, #G_ARENA]
    str     x3, [x28, #G_ACAP]
    str     xzr, [x28, #G_AUSED]
    bl      load
    cbz     x0, 2f
    mov     x19, x0
    ldr     x0, =s_cannot
    bl      outs
    mov     x0, x19
    bl      outs
    ldr     x0, =s_nl
    bl      outs
    bl      flush
    mov     x0, #2
    bl      u_exit
2:  ldr     w0, [x28, #G_SEQ]
    str     w0, [x28, #G_STEPS]
    ldr     x0, =s_model
    bl      outs
    ldr     x19, [x28, #G_MI]
    add     x19, x19, #64               // model name, up to 32 bytes
    mov     x20, #32
3:  ldrb    w0, [x19], #1
    cbz     w0, 4f
    bl      outc
    subs    x20, x20, #1
    b.ne    3b
4:  ldr     x0, =s_comma
    bl      outs
    ldr     x0, [x28, #G_MI + 8]
    bl      outn
    ldr     x0, =s_m1
    bl      outs
    ldrsw   x0, [x28, #G_DIM]
    bl      outu
    ldr     x0, =s_comma
    bl      outs
    ldrsw   x0, [x28, #G_NL]
    bl      outu
    ldr     x0, =s_m2
    bl      outs
    ldrsw   x0, [x28, #G_NH]
    bl      outu
    ldr     x0, =s_m3
    bl      outs
    ldrsw   x0, [x28, #G_VOC]
    bl      outn
    ldr     x0, =s_m4
    bl      outs
    ldrsw   x0, [x28, #G_SEQ]
    bl      outu
    ldr     x0, =s_m5
    bl      outs
    ldr     x0, =s_wm1
    bl      outs
    ldr     x0, [x28, #G_AUSED]
    bl      outn
    ldr     x0, =s_wm2
    bl      outs
    ldr     x0, [x28, #G_ACAP]
    bl      outn
    ldr     x0, =s_wm3
    bl      outs
    bl      help
    bl      show_settings
10: ldr     x0, =s_prompt
    bl      outs
    bl      flush
    bl      rdline
    tbnz    w0, #31, 90f
    add     x19, x28, #G_LINE
    ldrb    w1, [x19]
    cmp     w1, #'/'
    b.eq    11f
    mov     x0, x19
    bl      generate
    b       10b
11: mov     x0, x19
    ldr     x1, =s_quit
    bl      streq
    cbnz    w0, 90f
    mov     x0, x19
    ldr     x1, =s_helpc
    bl      streq
    cbnz    w0, 20f
    mov     x0, x19
    ldr     x1, =s_settingsc
    bl      streq
    cbnz    w0, 21f
    ldrb    w1, [x19, #1]
    cbz     w1, 20f
    ldrb    w2, [x19, #2]
    ldrb    w3, [x19, #3]
    cmp     w1, #'t'
    b.ne    15f
    cmp     w2, #'e'
    b.ne    13f
    add     x0, x19, #5                 // /temp T
    bl      parse_num
    cbz     w0, 29f
    fmov    s1, #2.0
    fcmp    s0, s1
    b.hi    29f
    str     s0, [x28, #G_TEMP]
    b       21f
13: cmp     w2, #'o'
    b.ne    29f
    cmp     w3, #'p'
    b.ne    14f
    add     x0, x19, #5                 // /topp P
    bl      parse_num
    cbz     w0, 29f
    fmov    s1, #1.0
    fcmp    s0, s1
    b.hi    29f
    str     s0, [x28, #G_TOPP]
    b       21f
14: cmp     w3, #'k'
    b.ne    29f
    add     x0, x19, #7                 // /tokens N
    bl      parse_num
    cbz     w0, 29f
    fmov    s1, #1.0
    fcmp    s0, s1
    b.lt    29f
    ldr     w1, [x28, #G_SEQ]
    scvtf   s1, w1
    fcmp    s0, s1
    b.hi    29f
    fcvtzs  w0, s0
    str     w0, [x28, #G_STEPS]
    b       21f
15: cmp     w1, #'s'
    b.ne    29f
    cmp     w2, #'e'
    b.ne    29f
    add     x0, x19, #5                 // /seed S
    bl      parse_num
    cbz     w0, 29f
    fcvtzu  x0, s0
    str     x0, [x28, #G_SEED]
    b       21f
20: bl      help
    b       30f
21: bl      show_settings
    b       30f
29: ldr     x0, =s_notund
    bl      outs
30: bl      flush
    b       10b
90: ldr     x0, =s_bye
    bl      outs
    bl      flush
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

.ltorg

// ================================================================= text
.section .rodata
s_banner:   .asciz "\nIntent to Silicon language model (bare metal, EL0, no operating system)\nEngine: hand-written ARM64 assembly\n"
s_nomodel:  .asciz "No model file is loaded. Start this image with run.sh (choice 5), which loads the model file at 0x08000000.\n"
s_cannot:   .asciz "[llm] cannot use the model: "
s_nomem:    .asciz "\n[llm] model needs more working memory than the arena has\n"
s_e_small:  .asciz "checkpoint too small"
s_e_shape:  .asciz "model shape not supported"
s_e_short:  .asciz "checkpoint shorter than its shape says"
s_e_tok:    .asciz "tokenizer damaged"
s_model:    .asciz "Model: "
s_comma:    .asciz ", "
s_m1:       .asciz " bytes. dim "
s_m2:       .asciz " layers, "
s_m3:       .asciz " heads, vocabulary "
s_m4:       .asciz ", context "
s_m5:       .asciz " tokens\n"
s_wm1:      .asciz "Working memory in use: "
s_wm2:      .asciz " of "
s_wm3:      .asciz " bytes\n"
s_help1:    .ascii "Type the start of a story and press Enter. An empty line lets the model start on its own.\n"
            .ascii "  /temp T    temperature 0 to 2 (0 = always the most likely word)\n"
            .ascii "  /topp P    top-p 0 to 1 (1 = off)\n"
            .asciz "  /tokens N  story length in tokens, 1 to "
s_help2:    .ascii "\n  /seed S    fixed random seed (0 = from the clock)\n"
            .asciz "  /settings  show the settings   /help  this list   /quit  stop\n"
s_set1:     .asciz "  temperature "
s_set2:     .asciz ", top-p "
s_set3:     .asciz ", tokens "
s_set4:     .asciz ", seed "
s_set5:     .asciz "from the clock"
s_nl:       .asciz "\n"
s_prompt:   .asciz "\nstory> "
s_quit:     .asciz "/quit"
s_helpc:    .asciz "/help"
s_settingsc:.asciz "/settings"
s_notund:   .asciz "[llm] not understood; /help lists the commands\n"
s_bye:      .asciz "Goodbye.\n"
s_toolong:  .asciz "[llm] prompt too long\n"
s_longer:   .asciz "[llm] prompt is longer than the story length; raise /tokens\n"
s_space:    .asciz " "
s_sum1:     .asciz "\n\n[llm] "
s_sum2:     .asciz " tokens ("
s_sum3:     .asciz " from the prompt, "
s_sum4:     .asciz " new) in "
s_sum5:     .asciz " s"
s_sum6:     .asciz ", "
s_sum7:     .asciz " tokens/s after the first"
