// uart.s - serial console driver (H616 UART0, 16550 compatible) and kernel
// print helpers.
// Justification: the calculator's only I/O channel is the serial console.

.include "platform.inc"

.section .text

// uart_init: UART0 clock gate and reset (CCU), PH0/PH1 to UART0 (GPIO),
// then 115200 8N1 with FIFOs, polled (no interrupts).
.global uart_init
uart_init:
    ldr     x1, =CCU_BASE
    ldr     w2, [x1, #CCU_UART_BGR]
    orr     w2, w2, #1                      // UART0 clock gate on
    orr     w2, w2, #(1 << 16)              // UART0 out of reset
    str     w2, [x1, #CCU_UART_BGR]
    ldr     x1, =GPIO_BASE
    ldr     w2, [x1, #GPIO_PH_CFG0]
    mov     w3, #0x77                       // PH0, PH1 function fields
    bic     w2, w2, w3
    mov     w3, #0x22                       // function 2: UART0_TX, UART0_RX
    orr     w2, w2, w3
    str     w2, [x1, #GPIO_PH_CFG0]
    ldr     x0, =UART0_BASE
    str     wzr, [x0, #UART_IER]            // polled, no interrupts
    mov     w2, #0x83                       // DLAB, 8 bits
    str     w2, [x0, #UART_LCR]
    mov     w2, #UART_DIVISOR
    str     w2, [x0, #UART_THR]             // DLL
    str     wzr, [x0, #UART_DLH]
    mov     w2, #0x03                       // 8N1, DLAB off
    str     w2, [x0, #UART_LCR]
    mov     w2, #0x07                       // FIFOs on, both cleared
    str     w2, [x0, #UART_FCR]
    mov     w2, #0x03                       // DTR, RTS
    str     w2, [x0, #UART_MCR]
    ret

// kputc(w0): write one byte; "\n" becomes "\r\n". Clobbers x1-x3.
.global kputc
kputc:
    cmp     w0, #10
    b.ne    uart_putraw
    mov     w3, w0
    mov     w0, #13
    ldr     x1, =UART0_BASE
1:  ldr     w2, [x1, #UART_LSR]
    tbz     w2, #LSR_THRE, 1b
    str     w0, [x1, #UART_THR]
    mov     w0, w3
// uart_putraw(w0): write one byte as is. Clobbers x1-x2.
.global uart_putraw
uart_putraw:
    ldr     x1, =UART0_BASE
2:  ldr     w2, [x1, #UART_LSR]
    tbz     w2, #LSR_THRE, 2b
    str     w0, [x1, #UART_THR]
    ret

// uart_getc -> w0: blocking read of one byte.
.global uart_getc
uart_getc:
    ldr     x1, =UART0_BASE
1:  ldr     w2, [x1, #UART_LSR]
    tbz     w2, #LSR_DR, 1b
    ldr     w0, [x1, #UART_THR]
    and     w0, w0, #0xFF
    ret

// uart_flush: wait until the transmitter is empty.
.global uart_flush
uart_flush:
    ldr     x1, =UART0_BASE
1:  ldr     w2, [x1, #UART_LSR]
    tbz     w2, #LSR_TEMT, 1b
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
