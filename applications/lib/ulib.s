// ulib.s - tiny EL0 support library: system call wrappers and printing.
.include "app.inc"
.section .text

// u_write(x0 = ptr, x1 = len) -> x0
.global u_write
u_write:
    mov     x2, x1
    mov     x1, x0
    mov     x0, #1
    mov     x8, #SYS_WRITE
    svc     #0
    ret

// u_read(x0 = buf, x1 = len) -> x0
.global u_read
u_read:
    mov     x2, x1
    mov     x1, x0
    mov     x0, #0
    mov     x8, #SYS_READ
    svc     #0
    ret

// u_exit(x0 = status)
.global u_exit
u_exit:
    mov     x8, #SYS_EXIT
    svc     #0
1:  b       1b

// u_puts(x0 = NUL-terminated string)
.global u_puts
u_puts:
    mov     x1, x0
1:  ldrb    w2, [x1]
    cbz     w2, 2f
    add     x1, x1, #1
    b       1b
2:  sub     x1, x1, x0
    b       u_write

// u_put_dec(x0 = signed 64-bit integer)
.global u_put_dec
u_put_dec:
    stp     x29, x30, [sp, #-48]!
    add     x3, sp, #48
    mov     x4, x3
    mov     x5, #0
    cmp     x0, #0
    b.ge    1f
    mov     x5, #1
    neg     x0, x0                      // INT64_MIN stays 2^63 as unsigned
1:  mov     x6, #10
2:  udiv    x7, x0, x6
    msub    x9, x7, x6, x0
    add     w9, w9, #'0'
    sub     x3, x3, #1
    strb    w9, [x3]
    mov     x0, x7
    cbnz    x0, 2b
    cbz     x5, 3f
    mov     w9, #'-'
    sub     x3, x3, #1
    strb    w9, [x3]
3:  mov     x0, x3
    sub     x1, x4, x3
    bl      u_write
    ldp     x29, x30, [sp], #48
    ret
