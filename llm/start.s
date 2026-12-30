// start.s - entry point, header and system calls of the language model
// application (EL0). The engine itself is freestanding C (llm.c).
.include "app.inc"
.equ SYS_I2S_MODEL, 500
.equ SYS_I2S_TICKS, 501
.equ APPF_FP,       2
.equ APPF_MODEL,    4

    APP_HEADER _app_start, (APPF_FP | APPF_MODEL), "llm-stories"

.section .text
.global _app_start
_app_start:
    bl      llm_main
    mov     x0, #0
    bl      u_exit
1:  b       1b

// u_model(info *out): out = {model, size, arena, arena_size}; returns model or 0
.global u_model
u_model:
    mov     x9, x0
    mov     x8, #SYS_I2S_MODEL
    svc     #0
    stp     x0, x1, [x9]
    stp     x2, x3, [x9, #16]
    ret

// u_ticks(u64 *freq) -> counter value (kernel reads CNTVCT_EL0 and CNTFRQ_EL0)
.global u_ticks
u_ticks:
    mov     x9, x0
    mov     x8, #SYS_I2S_TICKS
    svc     #0
    str     x1, [x9]
    ret
