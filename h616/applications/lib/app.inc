// app.inc - shared definitions for EL0 applications on the H616 target.
.equ SYS_READ,   63
.equ SYS_WRITE,  64
.equ SYS_EXIT,   93
.equ USER_BASE,       0x34000
.equ USER_STACK_TOP,  0x58000

// Application header read by the kernel loader (64 bytes).
.macro APP_HEADER entry, flags, name
    .section .app_header, "a"
    .ascii  "I2SAPP01"
    .quad   \entry
    .quad   __rx_size
    .quad   __rw_filesz
    .quad   __rw_memsz
    .quad   \flags
1:  .ascii  "\name"
    .space  16 - (. - 1b), 0
.endm
