/* console.c - the line commands shared by host and bare metal (spike) */
typedef unsigned long long u64;
void qw_info(void); void qw_flush(void); int qw_chat(const char *msg, int raw); void qw_reset(void); void qw_tokens(const char *s); void qw_logits(const char *s);
void plat_write(const char *s, u64 n);
extern float qw_temp, qw_topp; extern int qw_show_ids, qw_max_new;
static int pre(const char *s, const char *p) { while (*p) if (*s++ != *p++) return 0; return 1; }
static float num(const char *s) { float v = 0, sc = 0; for (; *s; s++) { if (*s == '.') sc = 1; else if (*s >= '0' && *s <= '9') { v = v * 10 + (*s - '0'); if (sc) sc *= 10; } else break; } return sc ? v / sc : v; }
static void say(const char *s) { u64 n = 0; while (s[n]) n++; plat_write(s, n); }
static void unesc(char *s) { char *o = s; for (; *s; s++) { if (s[0] == '\\' && s[1] == 'n') { *o++ = '\n'; s++; } else *o++ = *s; } *o = 0; }
void console_line(char *line) {
    if (!line[0]) return;
    if (pre(line, "/ids on")) { qw_show_ids = 1; say("[ids on]\n"); }
    else if (pre(line, "/ids off")) { qw_show_ids = 0; say("[ids off]\n"); }
    else if (pre(line, "/temp ")) { qw_temp = num(line + 6); say("[temperature set]\n"); }
    else if (pre(line, "/new ")) { qw_max_new = (int)num(line + 5); say("[reply length set]\n"); }
    else if (pre(line, "/reset")) { qw_reset(); say("[new conversation]\n"); }
    else if (pre(line, "/info")) qw_info();
    else if (pre(line, "/tok ")) { unesc(line + 5); qw_tokens(line + 5); }
    else if (pre(line, "/logits ")) { unesc(line + 8); qw_logits(line + 8); }
    else if (pre(line, "/raw ")) { unesc(line + 5); qw_reset(); qw_chat(line + 5, 1); qw_reset(); }
    else qw_chat(line, 0);
}
