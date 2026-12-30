/* chat.c - Intent to Silicon v0.7: the full-screen chat on the K230 (U-mode).
 *
 * The screen is a 40-column box like the K230 calculator: header, model line,
 * the conversation (13 rows, older lines scroll up; Up/Down arrows scroll back),
 * a status line, a command line and the input prompt below the box.
 * White text on black, no dimmed text.
 *
 * Commands: /new /info /help /temp N /long N /quit. For the tests (docs/chat.md):
 * /plain on|off (plain lines instead of the box), /ids on|off, /ctx N, /seed N.
 */
#include "engine.h"

long u_write(const void *buf, u64 len);
int u_getc(void);
void u_exit(long status);
void *u_model(u64 out[4]);
u64 u_ticks(void);

#define TICK_HZ 10000000ull
#define MODEL_MAX 0x3FFFF000ull
#define INNER 38          /* box width between the borders */
#define TEXTW 36          /* text columns inside the box */
#define AREA 13           /* conversation rows */
#define MAXLINES 600      /* conversation lines kept */
#define LINEB 160         /* bytes per line (UTF-8) */

void plat_poll(void) { (void)u_ticks(); }

/* ---------------- output ---------------- */
static char ob[8192]; static int on;
static void flush(void) { int o = 0; while (o < on) { int n = on - o > 4096 ? 4096 : on - o; u_write(ob + o, (u64)n); o += n; } on = 0; }
static void oc(char c) { if (on == (int)sizeof ob) flush(); ob[on++] = c; }
static void os(const char *s) { while (*s) oc(*s++); }
static void osn(const u8 *s, int n) { for (int i = 0; i < n; i++) oc((char)s[i]); }
static int slen(const char *s) { int n = 0; while (s[n]) n++; return n; }
static int fmt_u(char *b, u64 v) { char t[24]; int i = 0, n = 0; do { t[i++] = '0' + v % 10; v /= 10; } while (v); while (i) b[n++] = t[--i]; b[n] = 0; return n; }
static int fmt_n(char *b, u64 v) { /* thousands separators */
    char t[32]; int n = fmt_u(t, v), k = 0; for (int i = 0; i < n; i++) { b[k++] = t[i]; if ((n - 1 - i) % 3 == 0 && i != n - 1) b[k++] = ','; } b[k] = 0; return k; }
static int fmt_f(char *b, double f, int dec) { int k = 0; if (f < 0) { b[k++] = '-'; f = -f; } u64 m = 1; for (int i = 0; i < dec; i++) m *= 10;
    u64 c = (u64)(f * (double)m + 0.5); k += fmt_u(b + k, c / m); if (dec) { b[k++] = '.'; u64 r = c % m; for (int i = dec - 1; i >= 0; i--) { b[k + i] = '0' + r % 10; r /= 10; } k += dec; } b[k] = 0; return k; }
static void cat(char *d, const char *s) { int n = slen(d); while (*s) d[n++] = *s++; d[n] = 0; }
static void catu(char *d, u64 v) { char t[24]; fmt_u(t, v); cat(d, t); }
static void catn(char *d, u64 v) { char t[32]; fmt_n(t, v); cat(d, t); }
static void catf(char *d, double v, int dec) { char t[32]; fmt_f(t, v, dec); cat(d, t); }

/* ---------------- text width ---------------- */
static int u8len(u8 b) { return b < 0x80 ? 1 : b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1; }
static int cpwidth(const u8 *s, int n) {
    int cp = s[0]; if (n == 2) cp = ((s[0] & 31) << 6) | (s[1] & 63); else if (n == 3) cp = ((s[0] & 15) << 12) | ((s[1] & 63) << 6) | (s[2] & 63);
    else if (n == 4) cp = ((s[0] & 7) << 18) | ((s[1] & 63) << 12) | ((s[2] & 63) << 6) | (s[3] & 63);
    if (cp >= 0x300 && cp <= 0x36F) return 0;
    if ((cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF) ||
        (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60) || (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1FAFF) || cp >= 0x20000) return 2;
    return 1;
}
static int strwidth(const u8 *s, int n) { int w = 0; for (int i = 0; i < n;) { int l = u8len(s[i]); if (i + l > n) l = n - i; w += cpwidth(s + i, l); i += l; } return w; }

/* ---------------- conversation ---------------- */
enum { ST_TEXT, ST_YOU, ST_MODEL, ST_CHAT, ST_RED, ST_NOTE };
typedef struct { u8 st; u8 w; short n; u8 b[LINEB]; } Line;
static Line lines[MAXLINES]; static int nlines, first;   /* ring: lines first .. first+nlines-1 */
static int scroll;                                        /* rows scrolled back (Up arrow) */
static Line *ln(int i) { return &lines[(first + i) % MAXLINES]; }
static Line *newline(int st) {
    if (nlines == MAXLINES) { first = (first + 1) % MAXLINES; nlines--; }
    Line *l = ln(nlines++); l->st = (u8)st; l->w = 0; l->n = 0; return l;
}
static int open_line;      /* the last line takes more text */
static void conv_clear(void) { nlines = first = 0; open_line = 0; scroll = 0; }
static void conv_label(int st, const char *s) {
    if (nlines && (ln(nlines - 1)->n || ln(nlines - 1)->st != ST_TEXT)) newline(ST_TEXT);   /* blank line between messages */
    Line *l = newline(st); int n = slen(s); for (int i = 0; i < n && i < LINEB; i++) l->b[i] = (u8)s[i]; l->n = (short)n; l->w = (u8)n;
    open_line = 0;
}
static u8 pend[4]; static int npend;   /* bytes of a character split between tokens */
static void put_char(int st, const u8 *c, int n) {
    if (c[0] == '\n') { open_line = 0; newline(st); open_line = 1; return; }
    if (!open_line || !nlines) { newline(st); open_line = 1; }
    Line *l = ln(nlines - 1);
    int w = cpwidth(c, n);
    if (l->w + w > TEXTW || l->n + n > LINEB - 1) {
        /* wrap at the last space, if the line has one */
        int sp = -1; for (int i = l->n - 1; i > 0; i--) if (l->b[i] == ' ') { sp = i; break; }
        Line *m = newline(l->st); open_line = 1; l = ln(nlines - 2);
        if (sp > 0 && c[0] != ' ') { int k = 0; for (int i = sp + 1; i < l->n; i++) m->b[k++] = l->b[i]; m->n = (short)k; l->n = (short)sp; l->w = (u8)strwidth(l->b, l->n); m->w = (u8)strwidth(m->b, m->n); }
        l = m; if (c[0] == ' ' && l->n == 0) return;
    }
    for (int i = 0; i < n; i++) l->b[l->n++] = c[i];
    l->w = (u8)(l->w + w);
}
static void conv_bytes(int st, const u8 *s, int n) {
    for (int i = 0; i < n; i++) {
        u8 b = s[i];
        if (npend) { if ((b & 0xC0) == 0x80) { pend[npend++] = b; if (npend == u8len(pend[0])) { put_char(st, pend, npend); npend = 0; } continue; } npend = 0; }
        if (b >= 0xC0) { pend[0] = b; npend = 1; continue; }
        if (b == '\t') b = ' ';
        if (b == '\r' || (b < 0x20 && b != '\n') || b == 0x7F || (b & 0xC0) == 0x80) continue;
        put_char(st, &b, 1);
    }
}
static void conv_text(int st, const char *s) { conv_bytes(st, (const u8 *)s, slen(s)); open_line = 0; }
static void conv_textn(int st, const char *s) { open_line = 0; conv_text(st, s); }

/* ---------------- screen ---------------- */
static int plain;            /* test mode: plain lines, no box */
static int show_ids;
static char model_line[128], status[160];
static u8 input[1024]; static int ninput;
static const char *C_BORDER = "\x1b[36m", *C_RESET = "\x1b[0m";
static void hline(const char *l, const char *r) { os(C_BORDER); os(l); for (int i = 0; i < INNER; i++) os("\xe2\x94\x80"); os(r); os(C_RESET); os("\x1b[K\r\n"); }
static const char *style(int st) {
    switch (st) { case ST_YOU: return "\x1b[1;32m"; case ST_MODEL: return "\x1b[1;33m"; case ST_CHAT: return "\x1b[36m"; case ST_RED: return "\x1b[1;31m"; case ST_NOTE: return "\x1b[1;33m"; }
    return "\x1b[1;37m";
}
static void boxrow(const char *sty, const u8 *s, int n, int w) {
    os(C_BORDER); os("\xe2\x94\x82"); os(C_RESET); oc(' '); os(sty); osn(s, n); os(C_RESET);
    for (int i = w; i < TEXTW; i++) oc(' ');
    oc(' '); os(C_BORDER); os("\xe2\x94\x82"); os(C_RESET); os("\x1b[K\r\n");
}
static void boxtxt(const char *sty, const char *s) { boxrow(sty, (const u8 *)s, slen(s), strwidth((const u8 *)s, slen(s))); }
static int busy;             /* 1 while the model reads or writes */
static void draw_prompt(void) {
    if (plain) return;
    os("\r\x1b[K\x1b[1;32m> \x1b[0m\x1b[1;37m");
    if (!busy) { int s = 0, w = strwidth(input, ninput); while (w > INNER && s < ninput) { int l = u8len(input[s]); w -= cpwidth(input + s, l); s += l; } osn(input + s, ninput - s); }
    os("\x1b[0m\x1b[J");
}
static void draw(void) {
    if (plain) return;
    os("\x1b[H");
    hline("\xe2\x95\xad", "\xe2\x95\xae");
    boxtxt("\x1b[1;37m", "INTENT TO SILICON  CHAT   K230 v0.7");
    boxtxt("\x1b[36m", model_line);
    hline("\xe2\x94\x9c", "\xe2\x94\xa4");
    int last = nlines - scroll; if (last < 0) last = 0;
    int top = last - AREA; if (top < 0) top = 0;
    for (int r = 0; r < AREA; r++) {
        int i = top + r;
        if (r == 0 && top > 0) { boxtxt("\x1b[1;33m", "\xe2\x96\xb2 earlier messages above"); continue; }
        if (r == AREA - 1 && scroll > 0 && i < nlines) { boxtxt("\x1b[1;33m", "\xe2\x96\xbc more below (Down arrow)"); continue; }
        if (i < last) { Line *l = ln(i); boxrow(style(l->st), l->b, l->n, l->w); }
        else boxtxt("", "");
    }
    hline("\xe2\x94\x9c", "\xe2\x94\xa4");
    /* status: first word in colour, then white */
    { int k = 0; while (status[k] && status[k] != ' ') k++;
      const char *c0 = status[0] == 'R' && status[1] == 'e' && status[2] == 'a' && status[3] == 'd' && status[4] == 'i' ? "\x1b[1;33m" :
                       status[0] == 'W' ? "\x1b[1;33m" : status[0] == 'S' ? "\x1b[1;31m" : "\x1b[1;32m";
      os(C_BORDER); os("\xe2\x94\x82"); os(C_RESET); oc(' '); os(c0); osn((const u8 *)status, k); os("\x1b[0m\x1b[1;37m");
      os(status + k); os(C_RESET); int w = strwidth((const u8 *)status, slen(status)); for (int i = w; i < TEXTW; i++) oc(' ');
      oc(' '); os(C_BORDER); os("\xe2\x94\x82"); os(C_RESET); os("\x1b[K\r\n"); }
    boxtxt("\x1b[36m", busy ? "Ctrl-A then X stops QEMU" : "/new  /info  /help  /quit");
    hline("\xe2\x95\xb0", "\xe2\x95\xaf");
    draw_prompt();
    flush();
}

/* ---------------- model state ---------------- */
static const QwInfo *mi;
static u64 msize; static const u8 *mfile;
static float temp = 0.0f; static int max_new = 256, ctx_limit;
static int turns;
static double last_read_tps, last_write_tps; static u64 load_ticks;
static int seqb[2048];
static const char *wname(int t) { return t == 8 ? "Q8_0" : t == 2 ? "Q4_0" : t == 1 ? "F16" : t == 0 ? "F32" : t == 30 ? "BF16" : "?"; }
static int push(int *b, int n, int id) { if (n < (int)(sizeof seqb / sizeof seqb[0])) b[n++] = id; return n; }
static int add_text(int *b, int n, const char *s, int len) { int r = qw_encode(s, len, b + n, (int)(sizeof seqb / sizeof seqb[0]) - n); return r < 0 ? -1 : n + r; }
static void set_ready(void) {
    status[0] = 0; cat(status, "Ready. Memory "); catu(status, (mi->work_bytes + 500000) / 1000000); cat(status, " MB of 2 GB");
}
static void bar(char *d, int a, int b) { int f = b ? a * 11 / b : 0; for (int i = 0; i < 11; i++) cat(d, i < f ? "\xe2\x96\x88" : "\xe2\x96\x91"); }
static const char *model_label(void) { return (mi->arch[0] == 'q') ? "Qwen" : "Model"; }

/* build the prompt for one user message (ChatML); returns token count or -1 */
static int build_prompt(const char *msg, int ml) {
    int n = 0;
    if (turns > 0) { n = push(seqb, n, mi->im_end); n = add_text(seqb, n, "\n", 1); }
    else if (!mi->is_qwen3) { n = push(seqb, n, mi->im_start); n = add_text(seqb, n, "system\nYou are a helpful assistant.", 35); if (n < 0) return -1; n = push(seqb, n, mi->im_end); n = add_text(seqb, n, "\n", 1); }
    if (n < 0) return -1;
    n = push(seqb, n, mi->im_start); n = add_text(seqb, n, "user\n", 5); if (n < 0) return -1;
    n = add_text(seqb, n, msg, ml); if (n < 0) return -1;
    n = push(seqb, n, mi->im_end); n = add_text(seqb, n, "\n", 1); n = push(seqb, n, mi->im_start); n = add_text(seqb, n, "assistant\n", 10); if (n < 0) return -1;
    if (mi->is_qwen3 && mi->think_open >= 0 && mi->think_close >= 0) {   /* thinking off: an empty think block */
        n = push(seqb, n, mi->think_open); n = add_text(seqb, n, "\n\n", 2); n = push(seqb, n, mi->think_close); n = add_text(seqb, n, "\n\n", 2); }
    return n;
}
static void plain_ids(const char *what, const int *ids, int n) { if (!plain || !show_ids) return; os("["); os(what); for (int i = 0; i < n; i++) { char t[16]; t[0] = ' '; fmt_u(t + 1, (u64)ids[i]); os(t); } os("]\n"); flush(); }
static int genids[1024];

static void ask(const char *msg, int ml) {
    int n = build_prompt(msg, ml);
    if (n < 0) { conv_label(ST_CHAT, "Chat"); conv_textn(ST_TEXT, "That message is too long. Please send a shorter one."); set_ready(); draw(); return; }
    if (qw_pos() + n + 8 > ctx_limit) {
        qw_reset(); turns = 0; n = build_prompt(msg, ml);
        conv_label(ST_CHAT, "Chat"); char t[200]; t[0] = 0; cat(t, "This conversation reached "); catu(t, (u64)ctx_limit);
        cat(t, " tokens, so a new one started. The model no longer sees the earlier part."); conv_textn(ST_TEXT, t);
        if (plain) { os("[new conversation: context full]\n"); flush(); }
        if (n < 0 || n + 8 > ctx_limit) { conv_textn(ST_TEXT, "That message is too long for this model's memory."); set_ready(); draw(); return; }
    }
    if (plain) plain_ids("prompt ids", seqb, n);
    conv_label(ST_YOU, "You"); conv_bytes(ST_TEXT, (const u8 *)msg, ml); open_line = 0;
    busy = 1; scroll = 0;
    u64 t0 = u_ticks(); float *lg = 0;
    for (int i = 0; i < n; i++) {
        status[0] = 0; cat(status, "Reading  "); catu(status, (u64)(i + 1)); cat(status, " of "); catu(status, (u64)n); cat(status, "  "); bar(status, i + 1, n);
        draw();
        lg = qw_step(seqb[i], i == n - 1);
    }
    u64 t1 = u_ticks();
    conv_label(ST_MODEL, model_label());
    int gen = 0, ng = 0; u64 t2 = t1;
    while (lg) {
        int t = qw_sample(lg, temp);
        if (ng < 1024) genids[ng++] = t;
        if (qw_is_stop(t)) break;
        u8 pb[64]; int pn = qw_piece(t, pb, sizeof pb);
        if (plain) { osn(pb, pn); flush(); }
        conv_bytes(ST_TEXT, pb, pn); gen++;
        t2 = u_ticks();
        double s = (double)(t2 - t1) / TICK_HZ;
        status[0] = 0; cat(status, "Writing  "); catu(status, (u64)gen); cat(status, gen == 1 ? " token  " : " tokens  "); catf(status, s > 0 ? gen / s : 0, 1); cat(status, " tok/s");
        draw();
        if (gen >= max_new) break;
        if (qw_pos() + 1 >= ctx_limit) { conv_textn(ST_NOTE, "[stopped: the conversation is full; the next message starts a new one]"); break; }
        lg = qw_step(t, 1);
    }
    open_line = 0; npend = 0;
    u64 t3 = u_ticks();
    turns++;
    double rs = (double)(t1 - t0) / TICK_HZ, ws = (double)(t3 - t1) / TICK_HZ;
    last_read_tps = rs > 0 ? n / rs : 0; last_write_tps = ws > 0 && gen ? gen / ws : 0;
    busy = 0;
    status[0] = 0; cat(status, "Done  "); catu(status, (u64)gen); cat(status, gen == 1 ? " token  " : " tokens  "); catf(status, ws, ws < 10 ? 1 : 0); cat(status, " s  "); catf(status, last_write_tps, 1); cat(status, " tok/s");
    if (plain) {
        os("\n"); plain_ids("ids", genids, ng);
        char t[200]; t[0] = 0; cat(t, "[prompt "); catu(t, (u64)n); cat(t, " tokens in "); catf(t, rs, 1); cat(t, " s ("); catf(t, last_read_tps, 2); cat(t, " tok/s); reply ");
        catu(t, (u64)gen); cat(t, " tokens in "); catf(t, ws, 1); cat(t, " s ("); catf(t, last_write_tps, 2); cat(t, " tok/s); context "); catu(t, (u64)qw_pos()); cat(t, "/"); catu(t, (u64)ctx_limit); cat(t, "]\n");
        os(t); flush();
    }
    draw();
}

/* ---------------- commands ---------------- */
static int pre(const u8 *s, int n, const char *p) { int k = slen(p); if (n < k) return 0; for (int i = 0; i < k; i++) if (s[i] != (u8)p[i]) return 0; return 1; }
static double num(const u8 *s, int n, int *ok) { double v = 0, sc = 0; int any = 0; *ok = 1;
    for (int i = 0; i < n; i++) { u8 c = s[i]; if (c == ' ' && !any) continue; if (c == '.' && sc == 0) { sc = 1; continue; } if (c >= '0' && c <= '9') { v = v * 10 + (c - '0'); if (sc) sc *= 10; any = 1; } else { *ok = 0; break; } }
    if (!any) *ok = 0; return sc ? v / sc : v; }
static void chat_note(const char *s) { conv_label(ST_CHAT, "Chat"); conv_textn(ST_TEXT, s); if (plain) { os("["); os(s); os("]\n"); flush(); } draw(); }
static void cmd_help(void) {
    conv_label(ST_CHAT, "Chat"); conv_textn(ST_TEXT, "Commands, typed at the > prompt:");
    char t1[64], t2[64], t3[32];
    t1[0] = 0; cat(t1, "/temp N creativity, 0 to 1.5 (now "); catf(t1, temp, temp == (float)(int)temp ? 0 : 1); cat(t1, temp <= 0 ? ":" : ",");
    t2[0] = 0; cat(t2, temp <= 0 ? "        same answer every time)" : "        answers vary)");
    t3[0] = 0; cat(t3, "        (now "); catu(t3, (u64)max_new); cat(t3, ")");
    const char *h[] = { "/new    start a new conversation", "/info   model, sizes, memory, speed,", "        conversation length",
        t1, t2, "/long N longest answer in tokens", t3, "/quit   stop (back to Termux)", "Up/Down arrows scroll the chat", 0 };
    for (int i = 0; h[i]; i++) conv_textn(ST_TEXT, h[i]);
    if (plain) { os("[help]\n"); flush(); }
    set_ready(); draw();
}
static void cmd_info(void) {
    conv_label(ST_CHAT, "Chat"); char t[200];
    t[0] = 0; cat(t, "Model: "); if (mi->name_len) { int k = slen(t); for (u64 i = 0; i < mi->name_len && k < 150; i++) t[k++] = (char)mi->name[i]; t[k] = 0; } else cat(t, mi->arch); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "Layout "); cat(t, mi->arch); cat(t, ", "); catu(t, (u64)mi->n_layer); cat(t, " layers, width "); catu(t, (u64)mi->dim); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "Weights "); cat(t, wname(mi->wtype)); cat(t, ", "); catn(t, mi->params); cat(t, " numbers"); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "File "); catn(t, msize); cat(t, " B, read-only"); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "Working memory "); catn(t, mi->work_bytes); cat(t, " B"); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "Conversation "); catu(t, (u64)qw_pos()); cat(t, " of "); catu(t, (u64)ctx_limit); cat(t, " tokens"); conv_textn(ST_TEXT, t);
    t[0] = 0; cat(t, "Loaded in "); catf(t, (double)load_ticks / TICK_HZ, 2); cat(t, " s"); conv_textn(ST_TEXT, t);
    if (turns) { t[0] = 0; cat(t, "Last answer: read "); catf(t, last_read_tps, 2); cat(t, ", wrote "); catf(t, last_write_tps, 2); cat(t, " tok/s"); conv_textn(ST_TEXT, t); }
    conv_textn(ST_TEXT, "One RISC-V core, no operating system (QEMU k230)");
    if (plain) { os("[info "); os(mi->arch); os(" ctx "); char b[24]; fmt_u(b, (u64)qw_pos()); os(b); os("]\n"); flush(); }
    set_ready(); draw();
}
static void quit(void) {
    if (!plain) { os("\x1b[0m\r\n"); }
    os("[chat] stopping the K230\n"); flush(); u_exit(0);
}
static void line_entered(void) {
    u8 *s = input; int n = ninput;
    while (n && s[0] == ' ') { s++; n--; } while (n && s[n - 1] == ' ') n--;
    ninput = 0;
    if (!n) { draw(); return; }
    if (s[0] == '/') {
        int ok;
        if (pre(s, n, "/new")) { qw_reset(); turns = 0; conv_clear(); chat_note("New conversation. Type a question at the > prompt."); set_ready(); draw(); }
        else if (pre(s, n, "/info")) cmd_info();
        else if (pre(s, n, "/help")) cmd_help();
        else if (pre(s, n, "/quit")) quit();
        else if (pre(s, n, "/temp")) { double v = num(s + 5, n - 5, &ok); if (!ok || v > 1.5) chat_note("Use /temp with a number from 0 to 1.5, for example /temp 0.7");
            else { temp = (float)v; char t[96]; t[0] = 0; cat(t, "Creativity set to "); catf(t, v, v == (double)(int)v ? 0 : 1); cat(t, v <= 0 ? ": the same answer every time." : ": answers vary."); chat_note(t); } }
        else if (pre(s, n, "/long")) { double v = num(s + 5, n - 5, &ok); if (!ok || v < 1 || v > 1024) chat_note("Use /long with a number from 1 to 1024");
            else { max_new = (int)v; char t[80]; t[0] = 0; cat(t, "Longest answer set to "); catu(t, (u64)max_new); cat(t, " tokens."); chat_note(t); } }
        else if (pre(s, n, "/plain on")) { plain = 1; os("\x1b[0m\x1b[2J\x1b[H[plain mode]\n"); flush(); }
        else if (pre(s, n, "/plain off")) { plain = 0; os("\x1b[2J"); draw(); }
        else if (pre(s, n, "/ids on")) { show_ids = 1; if (plain) { os("[ids on]\n"); flush(); } }
        else if (pre(s, n, "/ids off")) { show_ids = 0; if (plain) { os("[ids off]\n"); flush(); } }
        else if (pre(s, n, "/ctx")) { double v = num(s + 4, n - 4, &ok); if (ok && v >= 32 && v <= mi->context) { ctx_limit = (int)v; qw_reset(); turns = 0; chat_note("Test setting: conversation length changed, new conversation."); } else chat_note("Use /ctx with a number from 32 to the model's context"); }
        else if (pre(s, n, "/seed")) { double v = num(s + 5, n - 5, &ok); if (ok) { qw_seed((u64)v); chat_note("Seed set."); } }
        else chat_note("Unknown command. Type /help for the list.");
        if (plain) { os("> "); flush(); }
        return;
    }
    if (plain) { os("You: "); osn(s, n); os("\n"); flush(); }
    static char msg[1024]; for (int i = 0; i < n; i++) msg[i] = (char)s[i]; msg[n] = 0;
    ask(msg, n);
    if (plain) { os("> "); flush(); }
}

/* ---------------- errors ---------------- */
static void fatal(const char *what, const char *why, const char *hint1, const char *hint2) {
    os("\x1b[0m\x1b[2J\x1b[H");
    conv_clear(); conv_text(ST_RED, what); if (why) { newline(ST_TEXT); conv_text(ST_TEXT, why); }
    if (hint1) { newline(ST_TEXT); conv_text(ST_TEXT, hint1); } if (hint2) conv_text(ST_TEXT, hint2);
    newline(ST_TEXT); conv_text(ST_NOTE, "Press Enter to stop the K230.");
    hline("\xe2\x95\xad", "\xe2\x95\xae"); boxtxt("\x1b[1;37m", "INTENT TO SILICON  CHAT   K230 v0.7"); boxtxt("\x1b[36m", model_line); hline("\xe2\x94\x9c", "\xe2\x94\xa4");
    for (int i = 0; i < nlines; i++) { Line *l = ln(i); boxrow(style(l->st), l->b, l->n, l->w); }
    hline("\xe2\x95\xb0", "\xe2\x95\xaf"); os("[chat] "); os(what); if (why) { os(" "); os(why); } os("\n\x1b[1;32m> \x1b[0m"); flush();
    for (;;) { int ch = u_getc(); if (ch == '\r' || ch == '\n' || ch < 0) break; }
    quit();
}

/* ---------------- main ---------------- */
void chat_main(void) {
    u64 m[4];
    os("\x1b[0m\x1b[2J\x1b[H"); flush();
    const u8 *model = (const u8 *)u_model(m);
    msize = m[1];
    /* the page before the file: size word, then an optional display name from run.sh */
    const u8 *page = model ? model - 4096 : 0;
    model_line[0] = 0;
    if (page && page[16] && page[16] != 0xFF) { int k = 0; while (k < 100 && page[16 + k] >= 0x20) { model_line[k] = (char)page[16 + k]; k++; } model_line[k] = 0; }
    if (!model) {
        cat(model_line, "no model");
        if (!m[1]) fatal("No model file was loaded.", "Start the chat with bash run.sh and choice 6, which loads one.", 0, 0);
        if (m[1] > MODEL_MAX) fatal("This model file is too big.", "It does not fit in the 1 GiB of K230 memory set aside for the model.", 0, 0);
        fatal("This is not a GGUF model file.", "Model files for the chat end in .gguf on Hugging Face.", 0, 0);
    }
    mfile = model;
    u64 t0 = u_ticks();
    const char *e = qw_load(model, msize, (u8 *)m[2], m[3], 1024);
    load_ticks = u_ticks() - t0;
    mi = qw_info();
    if (!model_line[0]) { if (mi->name_len) { int k = 0; for (u64 i = 0; i < mi->name_len && k < 22; i++) model_line[k++] = (char)mi->name[i]; model_line[k] = 0; } else cat(model_line, "model.gguf"); }
    if (e) {
        int wt = e[0] == 'w' && e[1] == 'e';
        fatal("This model file cannot be used:", e, wt ? "Use a Q8_0, Q4_0 or F16 GGUF file (on Hugging Face the" : 0, wt ? " file name says q8_0 or q4_0)." : 0);
    }
    if (!mi->has_chat) fatal("This model file cannot be used:", "it has no chat tokens (<|im_start|>, <|im_end|>), which the chat needs.", 0, 0);
    { char t[48]; t[0] = 0; cat(t, "  "); cat(t, wname(mi->wtype)); cat(t, "  "); catu(t, (msize + 500000) / 1000000); cat(t, " MB");
      int room = TEXTW - slen(t); if (strwidth((const u8 *)model_line, slen(model_line)) > room) { model_line[room - 1] = 0; cat(model_line, "~"); } cat(model_line, t); }
    ctx_limit = mi->context;
    char w[200]; w[0] = 0; cat(w, "Model loaded in "); catf(w, (double)load_ticks / TICK_HZ, 1); cat(w, " s. It runs bare metal on the K230, with no operating system. Type a question at the > prompt.");
    conv_label(ST_CHAT, "Chat"); conv_textn(ST_TEXT, w);
    set_ready();
    os("\x1b[2J"); draw();
    os("[chat] ready\x1b[1G\x1b[K"); /* marker for tests, erased at once */
    draw_prompt(); flush();
    for (;;) {
        int ch = u_getc();
        if (ch < 0) continue;
        if (ch == '\r' || ch == '\n') { if (!plain) os("\r\n"); line_entered(); continue; }
        if (ch == 127 || ch == 8) { if (ninput) { int i = ninput - 1; while (i > 0 && (input[i] & 0xC0) == 0x80) i--; ninput = i; } draw_prompt(); flush(); continue; }
        if (ch == 21) { ninput = 0; draw_prompt(); flush(); continue; }   /* Ctrl-U */
        if (ch == 27) {   /* ESC [ A / B / 5~ / 6~: scroll the conversation */
            int c1 = u_getc(); if (c1 != '[') continue; int c2 = u_getc(), page = 0;
            if (c2 == '5' || c2 == '6') { u_getc(); page = AREA - 2; }
            int step = page ? page : 1, maxs = nlines > AREA ? nlines - AREA + 1 : 0;
            if (c2 == 'A' || c2 == '5') scroll += step; else if (c2 == 'B' || c2 == '6') scroll -= step; else continue;
            if (scroll > maxs) scroll = maxs; if (scroll < 0) scroll = 0;
            draw(); continue;
        }
        if (ch < 0x20) continue;
        if (ninput < (int)sizeof input - 4) input[ninput++] = (u8)ch;
        if (plain) continue;
        if (ch < 0x80 || ch >= 0xC0) { draw_prompt(); flush(); } else { draw_prompt(); flush(); }
    }
}
