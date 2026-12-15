# app.inc - shared definitions for K230 U-mode applications.
.equ SYS_READ,   63
.equ SYS_WRITE,  64
.equ SYS_EXIT,   93
.equ USER_BASE,       0x40000000
.equ USER_STACK_TOP,  0x40100000

# Application header read by the kernel loader (64 bytes).
.macro APP_HEADER entry, flags, name
    .section .app_header, "a"
    .ascii  "I2SAPP01"
    .dword  \entry
    .dword  __rx_size
    .dword  __rw_filesz
    .dword  __rw_memsz
    .dword  \flags
1:  .ascii  "\name"
    .space  16 - (. - 1b), 0
.endm
