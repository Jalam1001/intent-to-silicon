# uart.s - S-mode kernel console on UART0 (16550, registers 4 bytes apart).
# The boot stage has already set the line format. The kernel reaches UART0
# through a kernel-only page mapping; applications reach it only through
# the read and write system calls.

.include "platform.inc"

.section .text
.global k_putc, k_puts, k_puthex, k_putdec, k_getc

# k_putc(a0 = byte). "\n" is sent as "\r\n" (the host terminal is in raw mode).
k_putc:
    li      t0, UART0_BASE
    li      t1, '\n'
    bne     a0, t1, 2f
    li      t1, '\r'
1:  lw      t2, UART_LSR(t0)
    andi    t2, t2, LSR_THRE
    beqz    t2, 1b
    sw      t1, UART_THR(t0)
2:  lw      t2, UART_LSR(t0)
    andi    t2, t2, LSR_THRE
    beqz    t2, 2b
    sw      a0, UART_THR(t0)
    ret

# k_puts(a0 = NUL-terminated string)
k_puts:
    addi    sp, sp, -16
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    mv      s0, a0
1:  lbu     a0, 0(s0)
    beqz    a0, 2f
    call    k_putc
    addi    s0, s0, 1
    j       1b
2:  ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 16
    ret

# k_puthex(a0 = value): "0x" and the hex digits, without leading zeros
k_puthex:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    sd      s1, 16(sp)
    mv      s0, a0
    li      a0, '0'
    call    k_putc
    li      a0, 'x'
    call    k_putc
    li      s1, 60
1:  srl     t0, s0, s1                  # skip leading zero digits
    bnez    t0, 2f
    beqz    s1, 2f
    addi    s1, s1, -4
    j       1b
2:  srl     a0, s0, s1
    andi    a0, a0, 15
    addi    a0, a0, '0'
    li      t0, '9'
    ble     a0, t0, 3f
    addi    a0, a0, 'a' - '9' - 1
3:  call    k_putc
    addi    s1, s1, -4
    bgez    s1, 2b
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    ld      s1, 16(sp)
    addi    sp, sp, 32
    ret

# k_putdec(a0 = unsigned value), decimal with thousands separators
k_putdec:
    addi    sp, sp, -48
    sd      ra, 0(sp)
    sd      s0, 8(sp)
    addi    s0, sp, 47                  # build digits backwards in 16..47
    sb      zero, 0(s0)
    li      t1, 10
    li      t2, 0                       # digit count
1:  remu    t0, a0, t1
    divu    a0, a0, t1
    addi    t0, t0, '0'
    li      t3, 3
    rem     t3, t2, t3
    bnez    t3, 2f
    beqz    t2, 2f
    addi    s0, s0, -1
    li      t3, ','
    sb      t3, 0(s0)
2:  addi    s0, s0, -1
    sb      t0, 0(s0)
    addi    t2, t2, 1
    bnez    a0, 1b
    mv      a0, s0
    call    k_puts
    ld      ra, 0(sp)
    ld      s0, 8(sp)
    addi    sp, sp, 48
    ret

# k_getc() -> a0 = next byte received (waits)
k_getc:
    li      t0, UART0_BASE
1:  lw      t1, UART_LSR(t0)
    andi    t1, t1, LSR_DR
    beqz    t1, 1b
    lw      a0, UART_RBR(t0)
    andi    a0, a0, 0xFF
    ret
