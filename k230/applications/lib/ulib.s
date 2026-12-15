# ulib.s - small U-mode library for K230 applications: buffered console
# output and input through the kernel's read/write/exit system calls.

.include "app.inc"

.equ OUTBUF_SIZE, 2048

.section .text
.global u_putc, u_putraw, u_puts, u_flush, u_getc, u_exit, u_put_dec, u_put_hex, u_syscall

# u_syscall(a0, a1, a2, a7) -> a0
u_syscall:
    ecall
    ret

# u_putraw(a0 = byte): append to the output buffer as is
u_putraw:
    la      t0, outlen
    ld      t1, 0(t0)
    la      t2, outbuf
    add     t2, t2, t1
    sb      a0, 0(t2)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    li      t2, OUTBUF_SIZE
    bgeu    t1, t2, u_flush
    ret

# u_putc(a0 = byte): "\n" becomes "\r\n" (raw terminal)
u_putc:
    li      t0, '\n'
    bne     a0, t0, u_putraw
    addi    sp, sp, -16
    sd      ra, 0(sp)
    li      a0, '\r'
    call    u_putraw
    li      a0, '\n'
    call    u_putraw
    ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# u_flush(): write the buffer out with one system call
u_flush:
    la      t0, outlen
    ld      a2, 0(t0)
    beqz    a2, 1f
    sd      zero, 0(t0)
    li      a0, 1
    la      a1, outbuf
    li      a7, SYS_WRITE
    ecall
1:  ret

# u_puts(a0 = string)
u_puts:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    mv      s0, a0
1:  lbu     a0, 0(s0)
    beqz    a0, 2f
    call    u_putc
    addi    s0, s0, 1
    j       1b
2:  ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# u_getc() -> a0 = byte (flushes pending output first, then waits)
u_getc:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    call    u_flush
    li      a0, 0
    addi    a1, sp, 8
    li      a2, 1
    li      a7, SYS_READ
    ecall
    blez    a0, 1f
    lbu     a0, 8(sp)
    j       2f
1:  li      a0, -1
2:  ld      ra, 0(sp)
    addi    sp, sp, 16
    ret

# u_exit(a0 = status)
u_exit:
    mv      s0, a0
    call    u_flush
    mv      a0, s0
    li      a7, SYS_EXIT
    ecall
1:  j       1b

# u_put_dec(a0 = signed value)
u_put_dec:
    addi    sp, sp, -48
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s1, a0
    bgez    a0, 1f
    li      a0, '-'
    call    u_putc
    neg     s1, s1
1:  addi    s0, sp, 47
    sb      zero, 0(s0)
    li      t1, 10
2:  remu    t0, s1, t1
    divu    s1, s1, t1
    addi    t0, t0, '0'
    addi    s0, s0, -1
    sb      t0, 0(s0)
    bnez    s1, 2b
    mv      a0, s0
    call    u_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 48
    ret

# u_put_hex(a0 = value): 0x and 16 digits
u_put_hex:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    li      a0, '0'
    call    u_putc
    li      a0, 'x'
    call    u_putc
    li      s1, 60
1:  srl     a0, s0, s1
    andi    a0, a0, 15
    addi    a0, a0, '0'
    li      t0, '9'
    ble     a0, t0, 2f
    addi    a0, a0, 'a' - '9' - 1
2:  call    u_putc
    addi    s1, s1, -4
    bgez    s1, 1b
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

.section .bss
.balign 8
outlen: .space 8
outbuf: .space OUTBUF_SIZE
