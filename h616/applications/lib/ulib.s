// ulib.s - small EL0 library: buffered console output and raw input through
// the kernel's read/write/exit system calls (AArch64 port of the K230 ulib).
// Register use follows AAPCS64: x0-x7 arguments, x19-x28 callee-saved.
.include "app.inc"

.equ OUTBUF_SIZE, 2048

.section .text
.global u_putc, u_putraw, u_puts, u_flush, u_getc, u_exit, u_put_dec, u_put_hex, u_syscall

// u_syscall(x0, x1, x2, x8 = number) -> x0
u_syscall:
    svc     #0
    ret

// u_putraw(w0 = byte): append to the output buffer as is
u_putraw:
    adrp    x9, outlen
    add     x9, x9, :lo12:outlen
    ldr     x10, [x9]
    add     x11, x9, #8                 // outbuf follows outlen
    strb    w0, [x11, x10]
    add     x10, x10, #1
    str     x10, [x9]
    cmp     x10, #OUTBUF_SIZE
    b.hs    u_flush
    ret

// u_putc(w0 = byte): "\n" becomes "\r\n" (raw terminal)
u_putc:
    cmp     w0, #10
    b.ne    u_putraw
    stp     x29, x30, [sp, #-16]!
    mov     w0, #13
    bl      u_putraw
    mov     w0, #10
    bl      u_putraw
    ldp     x29, x30, [sp], #16
    ret

// u_flush(): write the buffer out with one system call. Keeps x0.
u_flush:
    adrp    x9, outlen
    add     x9, x9, :lo12:outlen
    ldr     x2, [x9]
    cbz     x2, 1f
    str     xzr, [x9]
    mov     x12, x0
    mov     x0, #1
    add     x1, x9, #8
    mov     x8, #SYS_WRITE
    svc     #0
    mov     x0, x12
1:  ret

// u_puts(x0 = string)
u_puts:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
1:  ldrb    w0, [x19], #1
    cbz     w0, 2f
    bl      u_putc
    b       1b
2:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// u_getc() -> x0 = byte, or -1 (flushes pending output first, then waits)
u_getc:
    stp     x29, x30, [sp, #-16]!
    bl      u_flush
    sub     sp, sp, #16
    mov     x0, #0
    mov     x1, sp
    mov     x2, #1
    mov     x8, #SYS_READ
    svc     #0
    cmp     x0, #0
    b.le    1f
    ldrb    w0, [sp]
    b       2f
1:  mov     x0, #-1
2:  add     sp, sp, #16
    ldp     x29, x30, [sp], #16
    ret

// u_exit(x0 = status)
u_exit:
    bl      u_flush
    mov     x8, #SYS_EXIT
    svc     #0
1:  b       1b

// u_put_dec(x0 = signed value)
u_put_dec:
    stp     x29, x30, [sp, #-64]!
    str     x19, [sp, #16]
    mov     x19, x0
    tbz     x0, #63, 1f
    mov     w0, #'-'
    bl      u_putc
    neg     x19, x19
1:  add     x9, sp, #63
    strb    wzr, [x9]
    mov     x10, #10
2:  udiv    x11, x19, x10
    msub    x12, x11, x10, x19
    add     w12, w12, #'0'
    sub     x9, x9, #1
    strb    w12, [x9]
    mov     x19, x11
    cbnz    x19, 2b
    mov     x0, x9
    bl      u_puts
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret

// u_put_hex(x0 = value): 0x and 16 digits
u_put_hex:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    mov     x19, x0
    mov     w0, #'0'
    bl      u_putc
    mov     w0, #'x'
    bl      u_putc
    mov     x20, #60
1:  lsr     x0, x19, x20
    and     x0, x0, #15
    add     x0, x0, #'0'
    cmp     x0, #'9'
    b.le    2f
    add     x0, x0, #('a' - '9' - 1)
2:  bl      u_putc
    subs    x20, x20, #4
    b.ge    1b
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

.section .bss
.balign 8
outlen: .space 8
outbuf: .space OUTBUF_SIZE
