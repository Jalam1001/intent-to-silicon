/* llm.c - language model application for Intent to Silicon (EL0, no OS).
 *
 * A freestanding C port of the inference loop of karpathy/llama2.c run.c
 * (MIT licence, see llm/LICENSE-llama2.c): Llama-2 transformer forward pass,
 * BPE tokenizer and sampler. Differences from run.c: no libc (own math,
 * strings, memory), weights read in place from the read-only model file the
 * kernel maps, working memory from the kernel's arena, console through the
 * kernel's read/write system calls, a hash table instead of a sorted
 * vocabulary, a heap sort instead of qsort, a NEON matmul.
 */
#include <arm_neon.h>

typedef unsigned long u64;
typedef unsigned int u32;
typedef unsigned char u8;

/* ---- system calls (start.s, applications/lib/ulib.s) ---- */
long u_write(const void *buf, u64 len);
long u_read(void *buf, u64 len);
void u_exit(long status);
typedef struct { const u8 *model; u64 size; u8 *arena; u64 arena_size; } ModelInfo;
const u8 *u_model(ModelInfo *out);
u64 u_ticks(u64 *freq);

/* ---- tiny libc ---- */
void *memset(void *d, int c, u64 n) { u8 *p = d; while (n--) *p++ = (u8)c; return d; }
void *memcpy(void *d, const void *s, u64 n) { u8 *p = d; const u8 *q = s; while (n--) *p++ = *q++; return d; }
static u64 slen(const char *s) { u64 n = 0; while (s[n]) n++; return n; }
static int seq(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }

/* output is collected here and written in one system call per piece of text */
static char obuf[512]; static u64 olen;
static void flush(void) { if (olen) u_write(obuf, olen); olen = 0; }
static void outc(char c) { if (olen == sizeof obuf) flush(); obuf[olen++] = c; }
static void outs(const char *s) { while (*s) outc(*s++); }
static void outu(u64 v) { char b[24]; int i = 0; do { b[i++] = '0' + v % 10; v /= 10; } while (v); while (i) outc(b[--i]); }
static void outn(u64 v) {   /* with thousands separators */
    char b[32]; int i = 0, k = 0; do { if (k && k % 3 == 0) b[i++] = ','; b[i++] = '0' + v % 10; v /= 10; k++; } while (v);
    while (i) outc(b[--i]);
}
static void outf2(float f) { if (f < 0) { outc('-'); f = -f; } u64 c = (u64)(f * 100.0f + 0.5f); outu(c / 100); outc('.'); outc('0' + c / 10 % 10); outc('0' + c % 10); }

/* ---- math (no libm) ---- */
static float sqrt_(float x) { return __builtin_sqrtf(x); }        /* FSQRT */
static float exp_(float x) {
    if (x < -87.0f) return 0.0f;
    if (x > 88.0f) x = 88.0f;
    float k = (float)(int)(x * 1.44269504f + (x < 0 ? -0.5f : 0.5f));
    float r = x - k * 0.693145751953125f - k * 1.428606765330187e-06f;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * (0.008333334f + r * 0.0013888889f)))));
    union { float f; int i; } u; u.i = ((int)k + 127) << 23;
    return p * u.f;
}
static float log_(float x) {
    union { float f; int i; } u; u.f = x;
    int e = ((u.i >> 23) & 255) - 127; u.i = (u.i & 0x7FFFFF) | (127 << 23);
    float m = u.f; if (m > 1.41421356f) { m *= 0.5f; e++; }
    float t = (m - 1) / (m + 1), t2 = t * t;
    return 2 * t * (1 + t2 * (0.33333333f + t2 * (0.2f + t2 * (0.14285714f + t2 * 0.11111111f)))) + e * 0.69314718f;
}
static void sincos_(float x, float *s, float *c) {
    const float TWO_PI = 6.28318530718f, PI = 3.14159265359f, HALF_PI = 1.57079632679f;
    float n = (float)(long)(x / TWO_PI); x -= n * TWO_PI; if (x > PI) x -= TWO_PI; if (x < -PI) x += TWO_PI;
    float sign = 1.0f; if (x > HALF_PI) { x = PI - x; sign = -1.0f; } else if (x < -HALF_PI) { x = -PI - x; sign = -1.0f; }
    float x2 = x * x;
    *s = x * (1 - x2 / 6 * (1 - x2 / 20 * (1 - x2 / 42 * (1 - x2 / 72 * (1 - x2 / 110)))));
    *c = sign * (1 - x2 / 2 * (1 - x2 / 12 * (1 - x2 / 30 * (1 - x2 / 56 * (1 - x2 / 90 * (1 - x2 / 132))))));
}

/* ---- working memory: bump allocator in the kernel's arena ---- */
static u8 *arena; static u64 arena_cap, arena_used;
static void *alloc(u64 n) {
    n = (n + 63) & ~63UL;
    if (arena_used + n > arena_cap) { outs("\n[llm] model needs more working memory than the arena has\n"); flush(); u_exit(3); }
    void *p = arena + arena_used; arena_used += n; return p;   /* arena is zeroed by the kernel */
}

/* ---- model ---- */
typedef struct { int dim, hidden_dim, n_layers, n_heads, n_kv_heads, vocab_size, seq_len; } Config;
static Config p;
static const float *emb, *rms_att, *wq, *wk, *wv, *wo, *rms_ffn, *w1, *w2, *w3, *rms_fin, *wcls;
static float *x, *xb, *xb2, *hb, *hb2, *q, *kc, *vc, *att, *logits;
static int kv_dim, kv_mul, head_size;

static void rmsnorm(float *o, const float *in, const float *w, int n) {
    float ss = 0; for (int j = 0; j < n; j++) ss += in[j] * in[j];
    ss = 1.0f / sqrt_(ss / n + 1e-5f); for (int j = 0; j < n; j++) o[j] = w[j] * (ss * in[j]);
}
static void softmax(float *v, int n) {
    float m = v[0]; for (int i = 1; i < n; i++) if (v[i] > m) m = v[i];
    float s = 0; for (int i = 0; i < n; i++) { v[i] = exp_(v[i] - m); s += v[i]; }
    for (int i = 0; i < n; i++) v[i] /= s;
}
/* W (d,n) @ in (n,) -> out (d,). n is a multiple of 4 for every model here
   (checked at load), weights 4-byte aligned; 4 NEON lanes, then the lanes summed. */
static void matmul(float *out, const float *in, const float *w, int n, int d) {
    for (int i = 0; i < d; i++) {
        const float *r = w + (u64)i * n;
        float32x4_t a0 = vdupq_n_f32(0), a1 = vdupq_n_f32(0);
        int j = 0;
        for (; j + 8 <= n; j += 8) { a0 = vfmaq_f32(a0, vld1q_f32(r + j), vld1q_f32(in + j)); a1 = vfmaq_f32(a1, vld1q_f32(r + j + 4), vld1q_f32(in + j + 4)); }
        for (; j + 4 <= n; j += 4) a0 = vfmaq_f32(a0, vld1q_f32(r + j), vld1q_f32(in + j));
        out[i] = vaddvq_f32(vaddq_f32(a0, a1));
    }
}
static float *forward(int token, int pos) {
    int dim = p.dim, hd = p.hidden_dim; u64 L = p.n_layers;
    const float *row = emb + (u64)token * dim; for (int i = 0; i < dim; i++) x[i] = row[i];
    for (u64 l = 0; l < L; l++) {
        rmsnorm(xb, x, rms_att + l * dim, dim);
        u64 loff = l * p.seq_len * kv_dim; float *k = kc + loff + (u64)pos * kv_dim, *v = vc + loff + (u64)pos * kv_dim;
        matmul(q, xb, wq + l * dim * dim, dim, dim); matmul(k, xb, wk + l * dim * kv_dim, dim, kv_dim); matmul(v, xb, wv + l * dim * kv_dim, dim, kv_dim);
        for (int i = 0; i < dim; i += 2) {   /* RoPE */
            int hdm = i % head_size; float freq = exp_(-log_(10000.0f) * hdm / (float)head_size), fcr, fci; sincos_(pos * freq, &fci, &fcr);
            for (int r = 0; r < (i < kv_dim ? 2 : 1); r++) { float *vec = r ? k : q; float a = vec[i], b = vec[i + 1]; vec[i] = a * fcr - b * fci; vec[i + 1] = a * fci + b * fcr; }
        }
        for (int h = 0; h < p.n_heads; h++) {
            float *qh = q + h * head_size, *ah = att + (u64)h * p.seq_len;
            for (int t = 0; t <= pos; t++) { const float *kk = kc + loff + (u64)t * kv_dim + (h / kv_mul) * head_size; float s = 0; for (int i = 0; i < head_size; i++) s += qh[i] * kk[i]; ah[t] = s / sqrt_(head_size); }
            softmax(ah, pos + 1);
            float *o = xb + h * head_size; for (int i = 0; i < head_size; i++) o[i] = 0;
            for (int t = 0; t <= pos; t++) { const float *vv = vc + loff + (u64)t * kv_dim + (h / kv_mul) * head_size; float a = ah[t]; for (int i = 0; i < head_size; i++) o[i] += a * vv[i]; }
        }
        matmul(xb2, xb, wo + l * dim * dim, dim, dim); for (int i = 0; i < dim; i++) x[i] += xb2[i];
        rmsnorm(xb, x, rms_ffn + l * dim, dim);
        matmul(hb, xb, w1 + l * dim * hd, dim, hd); matmul(hb2, xb, w3 + l * dim * hd, dim, hd);
        for (int i = 0; i < hd; i++) { float a = hb[i]; a *= 1.0f / (1.0f + exp_(-a)); hb[i] = a * hb2[i]; }
        matmul(xb, hb, w2 + l * dim * hd, hd, dim); for (int i = 0; i < dim; i++) x[i] += xb[i];
    }
    rmsnorm(x, x, rms_fin, dim); matmul(logits, x, wcls, dim, p.vocab_size);
    return logits;
}

/* ---- tokenizer (llama2.c tokenizer.bin format), read in place ---- */
static const char **piece; static int *plen; static float *score; static int max_tok_len;
static int *htab; static u32 hmask;
static char strbuf[256];
static u32 hash(const char *s, int n) { u32 h = 2166136261u; for (int i = 0; i < n; i++) h = (h ^ (u8)s[i]) * 16777619u; return h; }
static int lookup(const char *s, int n) {
    for (u32 i = hash(s, n) & hmask;; i = (i + 1) & hmask) {
        int id = htab[i]; if (id < 0) return -1;
        if (plen[id] == n) { int k = 0; while (k < n && piece[id][k] == s[k]) k++; if (k == n) return id; }
    }
}
static int tok_load(const u8 *t, u64 size) {
    const u8 *end = t + size;
    if (size < 4) return 0;
    max_tok_len = *(const int *)t; t += 4;
    if (max_tok_len < 1 || max_tok_len > 64) return 0;
    piece = alloc((u64)p.vocab_size * sizeof(char *)); plen = alloc((u64)p.vocab_size * 4); score = alloc((u64)p.vocab_size * 4);
    for (int i = 0; i < p.vocab_size; i++) {
        if (t + 8 > end) return 0;
        memcpy(&score[i], t, 4); int n; memcpy(&n, t + 4, 4); t += 8;
        if (n < 0 || n > max_tok_len || t + n > end) return 0;
        piece[i] = (const char *)t; plen[i] = n; t += n;
    }
    u32 sz = 1; while (sz < (u32)p.vocab_size * 2) sz <<= 1; hmask = sz - 1;
    htab = alloc((u64)sz * 4); for (u32 i = 0; i < sz; i++) htab[i] = -1;
    for (int i = 0; i < p.vocab_size; i++) {   /* first occurrence wins, like a sorted bsearch on unique strings */
        if (lookup(piece[i], plen[i]) >= 0) continue;
        u32 j = hash(piece[i], plen[i]) & hmask; while (htab[j] >= 0) j = (j + 1) & hmask; htab[j] = i;
    }
    return 1;
}
/* encode text (BOS first), as run.c encode(t, text, 1, 0, ...) */
static int encode(const char *text, int *tokens) {
    int n = 0; tokens[n++] = 1;
    if (text[0]) { int sp = lookup(" ", 1); if (sp >= 0) tokens[n++] = sp; }   /* run.c assumes " " exists */
    int sl = 0;
    for (const char *c = text; *c; c++) {
        if ((*c & 0xC0) != 0x80) sl = 0;
        strbuf[sl++] = *c;
        if ((c[1] & 0xC0) == 0x80 && sl < 4) continue;
        int id = lookup(strbuf, sl);
        if (id != -1) tokens[n++] = id; else for (int i = 0; i < sl; i++) tokens[n++] = (u8)strbuf[i] + 3;
        sl = 0;
    }
    for (;;) {
        float best = -1e10f; int bid = -1, bidx = -1;
        for (int i = 0; i < n - 1; i++) {
            int a = plen[tokens[i]], b = plen[tokens[i + 1]];
            memcpy(strbuf, piece[tokens[i]], a); memcpy(strbuf + a, piece[tokens[i + 1]], b);
            int id = lookup(strbuf, a + b);
            if (id != -1 && score[id] > best) { best = score[id]; bid = id; bidx = i; }
        }
        if (bidx == -1) break;
        tokens[bidx] = bid; for (int i = bidx + 1; i < n - 1; i++) tokens[i] = tokens[i + 1]; n--;
    }
    return n;
}
static int hexv(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
/* decode and print one token, as run.c decode() + safe_printf() */
static void print_token(int prev, int tok) {
    const char *s = piece[tok]; int n = plen[tok];
    if (prev == 1 && n > 0 && s[0] == ' ') { s++; n--; }
    if (n == 6 && s[0] == '<' && s[1] == '0' && s[2] == 'x' && s[5] == '>' && hexv(s[3]) >= 0 && hexv(s[4]) >= 0) {
        u8 b = (u8)(hexv(s[3]) * 16 + hexv(s[4]));
        if ((b >= 32 && b < 127) || b == ' ' || (b >= 9 && b <= 13)) outc((char)b);
        return;
    }
    if (n == 1) { u8 b = (u8)s[0]; if (!((b >= 32 && b < 127) || (b >= 9 && b <= 13))) return; }
    for (int i = 0; i < n; i++) outc(s[i]);
}

/* ---- sampler, as run.c ---- */
typedef struct { float prob; int index; } ProbIndex;
static ProbIndex *probindex;
static u64 rng;
static u32 random_u32(void) { rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27; return (u32)((rng * 0x2545F4914F6CDD1Dull) >> 32); }
static float random_f32(void) { return (random_u32() >> 8) / 16777216.0f; }
static int argmax(const float *v, int n) { int m = 0; for (int i = 1; i < n; i++) if (v[i] > v[m]) m = i; return m; }
static void sift(ProbIndex *a, int i, int n) {   /* min-heap on prob, so the sort ends descending */
    for (;;) { int c = 2 * i + 1; if (c >= n) return; if (c + 1 < n && a[c + 1].prob < a[c].prob) c++;
        if (a[i].prob <= a[c].prob) return;
        ProbIndex t = a[i]; a[i] = a[c]; a[c] = t; i = c; }
}
static void sort_desc(ProbIndex *a, int n) {
    for (int i = n / 2 - 1; i >= 0; i--) sift(a, i, n);
    for (int e = n - 1; e > 0; e--) { ProbIndex t = a[0]; a[0] = a[e]; a[e] = t; sift(a, 0, e); }
}
static int sample(float *lg, float temp, float topp) {
    int n = p.vocab_size;
    if (temp == 0.0f) return argmax(lg, n);
    for (int i = 0; i < n; i++) lg[i] /= temp;
    softmax(lg, n);
    float coin = random_f32();
    if (topp <= 0 || topp >= 1) { float cdf = 0; for (int i = 0; i < n; i++) { cdf += lg[i]; if (coin < cdf) return i; } return n - 1; }
    int n0 = 0; float cutoff = (1.0f - topp) / (n - 1);
    for (int i = 0; i < n; i++) if (lg[i] >= cutoff) { probindex[n0].index = i; probindex[n0].prob = lg[i]; n0++; }
    sort_desc(probindex, n0);
    float cum = 0; int last = n0 - 1;
    for (int i = 0; i < n0; i++) { cum += probindex[i].prob; if (cum > topp) { last = i; break; } }
    float r = coin * cum, cdf = 0;
    for (int i = 0; i <= last; i++) { cdf += probindex[i].prob; if (r < cdf) return probindex[i].index; }
    return probindex[last].index;
}

/* ---- loading ---- */
static const char *load(const u8 *m, u64 size) {
    const u64 *h = (const u64 *)m;
    u64 ck_off = h[2], ck_size = h[3], tk_off = h[4], tk_size = h[5];
    if (ck_size < sizeof(Config)) return "checkpoint too small";
    const Config *c = (const Config *)(m + ck_off); p = *c;
    int shared = p.vocab_size > 0; if (!shared) p.vocab_size = -p.vocab_size;
    if (p.dim <= 0 || p.dim > 8192 || p.n_heads <= 0 || p.dim % p.n_heads || p.n_kv_heads <= 0 || p.n_heads % p.n_kv_heads
        || p.hidden_dim <= 0 || p.hidden_dim > 32768 || p.n_layers <= 0 || p.n_layers > 64 || p.vocab_size < 260 || p.vocab_size > 65536
        || p.seq_len <= 0 || p.seq_len > 4096 || p.dim % 4 || p.hidden_dim % 4) return "model shape not supported";
    head_size = p.dim / p.n_heads; kv_dim = p.dim * p.n_kv_heads / p.n_heads; kv_mul = p.n_heads / p.n_kv_heads;
    if (head_size % 2) return "model shape not supported";
    int dim = p.dim, hd = p.hidden_dim; u64 L = p.n_layers;
    u64 need = (u64)p.vocab_size * dim + L * dim + L * dim * dim + 2 * L * dim * kv_dim + L * dim * dim + L * dim + 3 * L * dim * hd + dim + (u64)p.seq_len * head_size;
    if (!shared) need += (u64)p.vocab_size * dim;
    if (sizeof(Config) + need * 4 > ck_size) return "checkpoint shorter than its shape says";
    const float *f = (const float *)(m + ck_off + sizeof(Config));
    emb = f; f += (u64)p.vocab_size * dim; rms_att = f; f += L * dim; wq = f; f += L * dim * dim; wk = f; f += L * dim * kv_dim; wv = f; f += L * dim * kv_dim;
    wo = f; f += L * dim * dim; rms_ffn = f; f += L * dim; w1 = f; f += L * dim * hd; w2 = f; f += L * hd * dim; w3 = f; f += L * dim * hd;
    rms_fin = f; f += dim; f += (u64)p.seq_len * head_size; wcls = shared ? emb : f;
    x = alloc(dim * 4); xb = alloc(dim * 4); xb2 = alloc(dim * 4); hb = alloc(hd * 4); hb2 = alloc(hd * 4); q = alloc(dim * 4);
    kc = alloc(L * p.seq_len * kv_dim * 4); vc = alloc(L * p.seq_len * kv_dim * 4);
    att = alloc((u64)p.n_heads * p.seq_len * 4); logits = alloc((u64)p.vocab_size * 4); probindex = alloc((u64)p.vocab_size * sizeof(ProbIndex));
    if (!tok_load(m + tk_off, tk_size)) return "tokenizer damaged";
    (void)size; return 0;
}

/* ---- console ---- */
static char line[512];
static int prompt_tokens[1100];
static float temp = 1.0f, topp = 0.9f; static int steps; static u64 seed;
static int rdline(void) {
    long n = u_read(line, sizeof line - 1); if (n <= 0) return -1;
    if (line[n - 1] == '\n') n--;
    line[n] = 0; return (int)n;
}
static int parse_num(const char *s, float *out) {   /* digits with an optional fraction */
    while (*s == ' ') s++;
    float v = 0, scale = 0; int any = 0;
    for (; *s; s++) { if (*s >= '0' && *s <= '9') { any = 1; if (scale) { v += (*s - '0') * scale; scale *= 0.1f; } else v = v * 10 + (*s - '0'); }
        else if (*s == '.' && !scale) scale = 0.1f; else if (*s == ' ') break; else return 0; }
    *out = v; return any;
}
static void show_settings(void) {
    outs("  temperature "); outf2(temp); outs(", top-p "); outf2(topp); outs(", tokens "); outu(steps);
    outs(", seed "); if (seed) outu(seed); else outs("from the clock"); outs("\n");
}
static void help(void) {
    outs("Type the start of a story and press Enter. An empty line lets the model start on its own.\n");
    outs("  /temp T    temperature 0 to 2 (0 = always the most likely word)\n");
    outs("  /topp P    top-p 0 to 1 (1 = off)\n");
    outs("  /tokens N  story length in tokens, 1 to "); outu(p.seq_len); outs("\n");
    outs("  /seed S    fixed random seed (0 = from the clock)\n");
    outs("  /settings  show the settings   /help  this list   /quit  stop\n");
}
static void generate(const char *text) {
    if (slen(text) * 2 + 3 > sizeof prompt_tokens / sizeof prompt_tokens[0]) { outs("[llm] prompt too long\n"); return; }
    int np = encode(text, prompt_tokens);
    if (np > steps) { outs("[llm] prompt is longer than the story length; raise /tokens\n"); return; }
    u64 hz; u64 s0 = u_ticks(&hz); u64 t1 = 0;
    rng = seed ? seed : (s0 | 1);
    int token = prompt_tokens[0], pos = 0, next, gen = 0;
    while (pos < steps) {
        float *lg = forward(token, pos);
        next = pos < np - 1 ? prompt_tokens[pos + 1] : sample(lg, temp, topp);
        if (pos >= np - 1) gen++;
        pos++;
        if (next == 1) break;
        print_token(token, next); flush();   /* every token is a system call, so the 5 s limit never hits */
        token = next;
        if (!t1) t1 = u_ticks(&hz);
    }
    u64 t2 = u_ticks(&hz);
    outs("\n\n[llm] "); outu(pos); outs(" tokens ("); outu(np - 1 < pos ? np - 1 : pos); outs(" from the prompt, "); outu(gen); outs(" new) in ");
    outf2((float)(t2 - s0) / (float)hz); outs(" s");
    if (pos > 1 && t2 > t1) { outs(", "); outf2((float)(pos - 1) * (float)hz / (float)(t2 - t1)); outs(" tokens/s after the first"); }
    outs("\n"); flush();
}
void llm_main(void) {
    ModelInfo mi;
    outs("\nIntent to Silicon language model (bare metal, EL0, no operating system)\n");
    if (!u_model(&mi)) {
        outs("No model file is loaded. Start this image with run.sh (choice 4), which loads the model file at 0x08000000.\n"); flush(); u_exit(2);
    }
    arena = mi.arena; arena_cap = mi.arena_size; arena_used = 0;
    const char *err = load(mi.model, mi.size);
    if (err) { outs("[llm] cannot use the model: "); outs(err); outs("\n"); flush(); u_exit(2); }
    steps = p.seq_len;
    outs("Model: "); { const char *nm = (const char *)mi.model + 64; for (int i = 0; i < 32 && nm[i]; i++) outc(nm[i]); }
    outs(", "); outn(mi.size); outs(" bytes. dim "); outu(p.dim); outs(", "); outu(p.n_layers); outs(" layers, "); outu(p.n_heads);
    outs(" heads, vocabulary "); outn(p.vocab_size); outs(", context "); outu(p.seq_len); outs(" tokens\n");
    outs("Working memory in use: "); outn(arena_used); outs(" of "); outn(arena_cap); outs(" bytes\n");
    help(); show_settings();
    for (;;) {
        outs("\nstory> "); flush();
        int n = rdline(); if (n < 0) break;
        if (line[0] == '/') {
            float v;
            if (seq(line, "/quit")) break;
            else if (seq(line, "/help")) help();
            else if (seq(line, "/settings")) show_settings();
            else if (!slen(line + 1)) help();
            else if (line[1] == 't' && line[2] == 'e' && parse_num(line + 5, &v) && v <= 2.0f) { temp = v; show_settings(); }
            else if (line[1] == 't' && line[2] == 'o' && line[3] == 'p' && parse_num(line + 5, &v) && v <= 1.0f) { topp = v; show_settings(); }
            else if (line[1] == 't' && line[2] == 'o' && line[3] == 'k' && parse_num(line + 7, &v) && v >= 1 && v <= p.seq_len) { steps = (int)v; show_settings(); }
            else if (line[1] == 's' && line[2] == 'e' && parse_num(line + 5, &v)) { seed = (u64)v; show_settings(); }
            else outs("[llm] not understood; /help lists the commands\n");
            flush(); continue;
        }
        generate(line);
    }
    outs("Goodbye.\n"); flush();
}
