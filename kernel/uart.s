// uart.s - serial console driver (PL011 UART0) and kernel print helpers.
// Justification: the calculator's only I/O channel is the serial console.

.include "platform.inc"

.section .text

// uart_init: GPIO14/15 to ALT0 (TXD0/RXD0), 115200 8N1 with FIFOs.
// Divisor assumes a 48 MHz UART clock (init_uart_clock=48000000 in
// config.txt on real hardware; QEMU ignores the divisor).
.global uart_init
uart_init:
    ldr     x0, =UART0_BASE
    str     wzr, [x0, #UART_CR]             // disable while configuring
    ldr     x1, =GPIO_BASE
    ldr     w2, [x1, #GPFSEL1]
    ldr     w3, =0x3F000                    // FSEL14, FSEL15 fields
    bic     w2, w2, w3
    ldr     w3, =0x24000                    // ALT0 for both
    orr     w2, w2, w3
    str     w2, [x1, #GPFSEL1]
    str     wzr, [x1, #GPPUD]               // no pull-up/down
    mov     x2, #150
1:  subs    x2, x2, #1
    b.ne    1b
    mov     w3, #(3 << 14)
    str     w3, [x1, #GPPUDCLK0]
    mov     x2, #150
2:  subs    x2, x2, #1
    b.ne    2b
    str     wzr, [x1, #GPPUDCLK0]
    mov     w2, #0x7FF
    str     w2, [x0, #UART_ICR]             // clear interrupts
    mov     w2, #26
    str     w2, [x0, #UART_IBRD]            // 48 MHz / (16 * 115200) = 26.04
    mov     w2, #3
    str     w2, [x0, #UART_FBRD]
    mov     w2, #0x70                       // 8 bits, FIFO enabled
    str     w2, [x0, #UART_LCRH]
    str     wzr, [x0, #UART_IMSC]           // polled, no interrupts
    mov     w2, #0x301                      // UARTEN | TXE | RXE
    str     w2, [x0, #UART_CR]
    ret

// kputc(w0): write one byte; "\n" becomes "\r\n". Clobbers x1-x3.
.global kputc
kputc:
    ldr     x1, =UART0_BASE
    cmp     w0, #10
    b.ne    2f
1:  ldr     w2, [x1, #UART_FR]
    tbnz    w2, #5, 1b                      // TXFF
    mov     w3, #13
    str     w3, [x1, #UART_DR]
2:  ldr     w2, [x1, #UART_FR]
    tbnz    w2, #5, 2b
    str     w0, [x1, #UART_DR]
    ret

// uart_getc -> w0: blocking read of one byte.
.global uart_getc
uart_getc:
    ldr     x1, =UART0_BASE
1:  ldr     w2, [x1, #UART_FR]
    tbnz    w2, #4, 1b                      // RXFE
    ldr     w0, [x1, #UART_DR]
    and     w0, w0, #0xFF
    ret

// uart_flush: wait until the transmitter is idle.
.global uart_flush
uart_flush:
    ldr     x1, =UART0_BASE
1:  ldr     w2, [x1, #UART_FR]
    tbnz    w2, #3, 1b                      // BUSY
    ret

// kputs(x0 = NUL-terminated string)
.global kputs
kputs:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
1:  ldrb    w0, [x19], #1
    cbz     w0, 2f
    bl      kputc
    b       1b
2:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// kput_hex(x0): "0x" followed by hex digits, no leading zeros.
.global kput_hex
kput_hex:
    stp     x29, x30, [sp, #-48]!
    stp     x19, x20, [sp, #16]
    str     x21, [sp, #32]
    mov     x19, x0
    mov     w0, #'0'
    bl      kputc
    mov     w0, #'x'
    bl      kputc
    mov     x20, #60
    mov     x21, #0
1:  lsr     x0, x19, x20
    and     x0, x0, #0xF
    cbnz    x21, 2f
    cbnz    x0, 2f
    cbz     x20, 2f
    b       3f
2:  mov     x21, #1
    cmp     x0, #10
    b.lo    4f
    add     x0, x0, #('a' - 10)
    b       5f
4:  add     x0, x0, #'0'
5:  bl      kputc
3:  cbz     x20, 6f
    sub     x20, x20, #4
    b       1b
6:  ldr     x21, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// kput_dec(x0): unsigned decimal.
.global kput_dec
kput_dec:
    stp     x29, x30, [sp, #-64]!
    str     x19, [sp, #16]
    add     x19, sp, #63
    strb    wzr, [x19]
    mov     x1, #10
1:  udiv    x2, x0, x1
    msub    x3, x2, x1, x0
    add     w3, w3, #'0'
    sub     x19, x19, #1
    strb    w3, [x19]
    mov     x0, x2
    cbnz    x0, 1b
    mov     x0, x19
    bl      kputs
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret
