/* bm.c - spike bare-metal driver for QEMU k230: UART0 console, model at 0x10000000 (size at 0x0FFFF000). */
typedef unsigned long long u64; typedef unsigned int u32;
const char *qw_load(const unsigned char *file, u64 size, unsigned char *mem, u64 memsize, int seq);
void qw_info(void); void qw_flush(void); void console_line(char *line);
#define UART ((volatile u32 *)0x91400000ul)
#define MODEL_ADDR 0x10000000ul
#define MODEL_SIZE_ADDR 0x0FFFF000ul
#define ARENA_ADDR 0x48000000ul
#define ARENA_END  0x80000000ul
static void uputc(char ch) { while (!(UART[0x14 / 4] & 0x20)) ; UART[0] = (u32)(unsigned char)ch; }
void plat_write(const char *s, u64 n) { for (u64 i = 0; i < n; i++) { if (s[i] == '\n') uputc('\r'); uputc(s[i]); } }
u64 plat_ticks(void) { u64 t; __asm__ volatile("rdtime %0" : "=r"(t)); return t; }
u64 plat_freq(void) { return 10000000ull; }
static void puts_(const char *s) { u64 n = 0; while (s[n]) n++; plat_write(s, n); }
static int ugetc(void) { while (!(UART[0x14 / 4] & 1)) ; return (int)(UART[0] & 0xFF); }
static char line[2048];
static void uart_init(void) { UART[1] = 0; UART[3] = 0x80; UART[0] = 27; UART[1] = 0; UART[3] = 3; UART[2] = 7; UART[4] = 3; }
void bm_main(void) {
    uart_init();
    puts_("\nIntent to Silicon spike: Qwen on bare-metal RISC-V K230 (QEMU)\n");
    u64 size = *(volatile u64 *)MODEL_SIZE_ADDR;
    u64 t0 = plat_ticks();
    const char *e = qw_load((const unsigned char *)MODEL_ADDR, size, (unsigned char *)ARENA_ADDR, ARENA_END - ARENA_ADDR, 1024);
    if (e) { puts_("load error: "); puts_(e); puts_("\n"); for (;;) ; }
    u64 t1 = plat_ticks();
    qw_info();
    { char b[32]; int i = 0; u64 ms = (t1 - t0) / 10000; char d[24]; int k = 0; do { d[k++] = '0' + ms % 10; ms /= 10; } while (ms); while (k) b[i++] = d[--k]; b[i] = 0; puts_("  load time "); puts_(b); puts_(" ms\n"); }
    for (;;) {
        puts_("> "); int n = 0;
        for (;;) { int ch = ugetc();
            if (ch == '\r' || ch == '\n') { puts_("\n"); break; }
            if (ch == 127 || ch == 8) { if (n) { n--; puts_("\b \b"); } continue; }
            if (ch == 4) { puts_("\n[bye]\n"); *(volatile u32 *)0x91106000ul = 0; for (;;) ; }
            if (n < (int)sizeof line - 1) { line[n++] = (char)ch; char cc = (char)ch; plat_write(&cc, 1); }
        }
        line[n] = 0; console_line(line);
    }
}
