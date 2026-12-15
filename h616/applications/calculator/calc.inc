// calc.inc - shared definitions for the calculator's source files.
.include "app.inc"

// error codes returned by eval (0 = success); messages in calc.s
.equ E_SYNTAX,     1
.equ E_DIV0,       2
.equ E_SQRT,       3
.equ E_OVERFLOW,   4
.equ E_NEGPOW,     5
.equ E_RANGE,      6
.equ E_NAME,       7
.equ E_PAREN,      8
.equ E_DEPTH,      9
.equ E_NAN,        10
.equ E_INCOMPLETE, 11
.equ E_NORESULT,   12                  // m+, m-, ms before any result
.equ E_COUNT,      13

.equ MAX_DEPTH,    40
