/* engine.c - Intent to Silicon v0.7: freestanding inference engine for small
 * language models in GGUF files (as downloaded from Hugging Face), for the K230
 * chat app (U-mode, no libc). Reads the GGUF metadata, tensors and tokenizer;
 * runs Qwen2 / Qwen3 / Llama-layout transformers with Q8_0 or Q4_0 weights
 * (activations quantized to Q8_0 as llama.cpp does), F16, BF16 or F32; byte-level
 * BPE tokenizer with the Qwen2 pre-tokenizer; KV cache in fp16.
 * The arithmetic follows llama.cpp's CPU code (ggml) so that results can be
 * checked against it; tests/k230chat compares the two.
 * The same file builds for the host (tests) with -DQW_HOST. */
#include "engine.h"
void plat_poll(void);   /* called often during long work: keeps the kernel's run timer fed */

void *memset(void *d, int c, unsigned long n) { u8 *p = d; while (n--) *p++ = (u8)c; return d; }
void *memcpy(void *d, const void *s, unsigned long n) { u8 *p = d; const u8 *q = s; while (n--) *p++ = *q++; return d; }

/* ---------------- math ---------------- */
static float sqrtf_(float x) { return __builtin_sqrtf(x); }
static double exp_d(double x) {   /* setup only */
    double k = (double)(i64)(x * 1.4426950408889634 + (x < 0 ? -0.5 : 0.5));
    double r = x - k * 0.6931471805599453;
    double s = 1 + r * (1 + r * (1.0 / 2 + r * (1.0 / 6 + r * (1.0 / 24 + r * (1.0 / 120 + r * (1.0 / 720 + r * (1.0 / 5040 + r * (1.0 / 40320 +
               r * (1.0 / 362880 + r * (1.0 / 3628800 + r * (1.0 / 39916800 + r * (1.0 / 479001600 + r * (1.0 / 6227020800.0)))))))))))));
    union { double d; i64 i; } u; u.i = (i64)((i64)k + 1023) << 52; return s * u.d;
}
static float expf_acc(float x) { if (x < -104.0f) return 0.0f; if (x > 88.7f) x = 88.7f; return (float)exp_d((double)x); }   /* as libm expf */
static double log_d(double x) {
    union { double d; i64 i; } u; u.d = x;
    int e = (int)((u.i >> 52) & 2047) - 1023; u.i = (u.i & 0xFFFFFFFFFFFFFll) | (1023ll << 52);
    double m = u.d; if (m > 1.4142135623730951) { m *= 0.5; e++; }
    double t = (m - 1) / (m + 1), t2 = t * t, s = 0, p = t;
    for (int i = 1; i < 40; i += 2) { s += p / i; p *= t2; }
    return 2 * s + e * 0.6931471805599453;
}
static void sincos_d(double x, double *s, double *c) {
    const double TWO_PI = 6.283185307179586;
    double n = (double)(i64)(x / TWO_PI); x -= n * TWO_PI;
    if (x > 3.141592653589793) x -= TWO_PI; if (x < -3.141592653589793) x += TWO_PI;
    double x2 = x * x, ts = x, tc = 1, ss = x, cc = 1;
    for (int i = 1; i < 14; i++) { ts *= -x2 / ((2 * i) * (2 * i + 1)); tc *= -x2 / ((2 * i - 1) * (2 * i)); ss += ts; cc += tc; }
    *s = ss; *c = cc;
}

/* fp16 <-> fp32 */
static float *f16tab;   /* 65536 entries, built at load */
static float h2f_slow(u16 h) {
    u32 s = (u32)(h >> 15) << 31, e = (h >> 10) & 31, m = h & 1023, b;
    if (e == 0) { if (!m) b = s; else { e = 127 - 15 + 1; while (!(m & 1024)) { m <<= 1; e--; } m &= 1023; b = s | (e << 23) | (m << 13); } }
    else if (e == 31) b = s | 0x7F800000 | (m << 13);
    else b = s | ((e + 127 - 15) << 23) | (m << 13);
    union { u32 u; float f; } v; v.u = b; return v.f;
}
static u16 f2h(float f) {   /* round to nearest even, as ggml's GGML_FP32_TO_FP16 */
    union { float f; u32 u; } v; v.f = f; u32 x = v.u, s = (x >> 16) & 0x8000; i32 e = (i32)((x >> 23) & 255) - 127 + 15; u32 m = x & 0x7FFFFF;
    if (((x >> 23) & 255) == 255) return (u16)(s | 0x7C00 | (m ? 0x200 : 0));
    if (e >= 31) return (u16)(s | 0x7C00);
    if (e <= 0) { if (e < -10) return (u16)s; m |= 0x800000; u32 sh = (u32)(14 - e); u32 hm = m >> sh, rem = m & ((1u << sh) - 1), half = 1u << (sh - 1);
        if (rem > half || (rem == half && (hm & 1))) hm++; return (u16)(s | hm); }
    u32 hm = m >> 13, rem = m & 0x1FFF; u32 r = (u32)(s | ((u32)e << 10) | hm);
    if (rem > 0x1000 || (rem == 0x1000 && (hm & 1))) r++;
    return (u16)r;
}
#define H2F(p) (f16tab[(u32)(p)[0] | ((u32)(p)[1] << 8)])
static float bf2f(u16 h) { union { u32 u; float f; } v; v.u = (u32)h << 16; return v.f; }

/* ---------------- arena ---------------- */
static u8 *arena; static u64 arena_cap, arena_used;
static void *alloc(u64 n) {
    n = (n + 63) & ~63ull;
    if (arena_used + n > arena_cap) return 0;
    void *p = arena + arena_used; arena_used += n; return p;   /* the arena comes zeroed (kernel / calloc) and is never reused */
}

/* ---------------- GGUF ---------------- */
typedef struct { const u8 *s; u64 n; } Str;
static int str_eq(Str a, const char *b) { u64 i = 0; for (; i < a.n; i++) if (!b[i] || a.s[i] != (u8)b[i]) return 0; return b[i] == 0; }
static const u8 *gp, *gbeg, *gend; static int gbad;
static u64 g_u(int nb) { if (gp + nb > gend) { gbad = 1; return 0; } u64 v = 0; for (int i = 0; i < nb; i++) v |= (u64)gp[i] << (8 * i); gp += nb; return v; }
static Str g_str(void) { Str s; s.n = g_u(8); s.s = gp; if (gbad || s.n > (u64)(gend - gp)) { gbad = 1; s.n = 0; return s; } gp += s.n; return s; }
static int tsize(u32 t) { switch (t) { case 0: case 1: case 7: return 1; case 2: case 3: return 2; case 4: case 5: case 6: return 4; case 10: case 11: case 12: return 8; } return -1; }
static void g_skip(u32 t) {
    if (t == 8) { g_str(); return; }
    if (t == 9) { u32 et = (u32)g_u(4); u64 n = g_u(8); if (et == 8) { for (u64 i = 0; i < n && !gbad; i++) g_str(); } else { int sz = tsize(et); if (sz < 0 || n > (u64)(gend - gp) / (u64)sz) { gbad = 1; return; } gp += n * sz; } return; }
    int sz = tsize(t); if (sz < 0) { gbad = 1; return; } g_u(sz);
}
static double g_num(u32 t) {   /* read a scalar of any numeric type */
    union { u32 u; float f; } a; union { u64 u; double d; } b;
    switch (t) { case 0: return (double)(u8)g_u(1); case 1: return (double)(i8)g_u(1); case 2: return (double)(u16)g_u(2); case 3: return (double)(short)g_u(2);
        case 4: return (double)(u32)g_u(4); case 5: return (double)(i32)g_u(4); case 6: a.u = (u32)g_u(4); return a.f; case 7: return (double)g_u(1);
        case 10: return (double)g_u(8); case 11: return (double)(i64)g_u(8); case 12: b.u = g_u(8); return b.d; }
    gbad = 1; return 0;
}

enum { T_F32 = 0, T_F16 = 1, T_Q4_0 = 2, T_Q8_0 = 8, T_BF16 = 30 };
typedef struct { Str name; u32 nd; u64 ne[4]; u32 type; u64 off; const u8 *data; } TInfo;
static TInfo *tinfo; static u64 ntensors;
typedef struct { const u8 *d; u32 type; int cols, rows; u64 rowbytes; } W;

/* model config */
typedef struct {
    char arch[16]; int is_qwen3, has_qkv_bias;
    int n_layer, dim, ffn, n_head, n_kv, hd, vocab, ctx_train, seq;
    float eps; double rope_base;
    Str name, size_label, file_type_s;
} Cfg;
static Cfg c;
typedef struct { const float *attn_norm, *ffn_norm, *bq, *bk, *bv, *qn, *kn; W wq, wk, wv, wo, wg, wu, wd; } Layer;
static Layer *L; static W tok_emb, wout; static const float *out_norm;
/* state */
static float *x, *xb, *xb2, *hb, *hb2, *q, *kbuf, *vbuf, *att, *logits, *ropec, *ropes, *inv_freq;
static i8 *qx; static float *dx;
static u16 *kc, *vc;   /* [layer][seq][n_kv*hd] fp16 */
static int kv_dim; static float theta_scale;

/* tokenizer */
static Str *tok; static i32 *ttype; static int ntok; static Str *merge; static int nmerge;
static i32 *thash, *mhash; static u32 thmask, mhmask;
static int bos_id = -1, eos_id = -1, im_start = -1, im_end = -1, endoftext = -1, think_open = -1, think_close = -1;
static int add_bos;
typedef short i16;
static u16 byte2cp[256]; static i16 cp2byte_tab[512];

static u32 hashb(const u8 *s, u64 n) { u32 h = 2166136261u; for (u64 i = 0; i < n; i++) h = (h ^ s[i]) * 16777619u; return h; }
static int tok_lookup(const u8 *s, u64 n) {
    for (u32 h = hashb(s, n) & thmask;; h = (h + 1) & thmask) { i32 i = thash[h]; if (i < 0) return -1;
        if (tok[i].n == n) { u64 k = 0; while (k < n && tok[i].s[k] == s[k]) k++; if (k == n) return i; } }
}
static int merge_rank(const u8 *a, u64 an, const u8 *b, u64 bn) {
    u8 key[256]; if (an + bn + 1 > sizeof key) return -1;
    memcpy(key, a, an); key[an] = ' '; memcpy(key + an + 1, b, bn); u64 n = an + bn + 1;
    for (u32 h = hashb(key, n) & mhmask;; h = (h + 1) & mhmask) { i32 i = mhash[h]; if (i < 0) return -1;
        if (merge[i].n == n) { u64 k = 0; while (k < n && merge[i].s[k] == key[k]) k++; if (k == n) return i; } }
}

static const char *errmsg;
static QwInfo info;
static TInfo *find_t(const char *name) { for (u64 i = 0; i < ntensors; i++) if (str_eq(tinfo[i].name, name)) return &tinfo[i]; return 0; }
static char nb[64];
static const char *lname(int l, const char *suf) { /* "blk.<l>.<suf>" */
    int n = 0; const char *p = "blk."; while (*p) nb[n++] = *p++; char d[8]; int k = 0; do { d[k++] = '0' + l % 10; l /= 10; } while (l); while (k) nb[n++] = d[--k];
    nb[n++] = '.'; while (*suf && n < 63) nb[n++] = *suf++; nb[n] = 0; return nb; }
static int typed_rowbytes(u32 t, int cols, u64 *rb) {
    switch (t) { case T_F32: *rb = (u64)cols * 4; return 1; case T_F16: case T_BF16: *rb = (u64)cols * 2; return 1;
        case T_Q8_0: if (cols % 32) return 0; *rb = (u64)cols / 32 * 34; return 1; case T_Q4_0: if (cols % 32) return 0; *rb = (u64)cols / 32 * 18; return 1; }
    return 0;
}
static int get_w(const char *name, int cols, int rows, W *w) {
    TInfo *t = find_t(name); if (!t) { errmsg = name; return 0; }
    if ((int)t->ne[0] != cols || (t->nd > 1 ? (int)t->ne[1] : 1) != rows) { errmsg = "a tensor has a shape this program does not expect"; return 0; }
    if (!typed_rowbytes(t->type, cols, &w->rowbytes)) { errmsg = t->type == 12 ? "weights are Q4_K, which this program does not read" : t->type == 14 ? "weights are Q6_K, which this program does not read" : "weights are in a type this program does not read"; return 0; }
    if (t->data + w->rowbytes * rows > gend) { errmsg = "the file is cut short (it may not have finished downloading)"; return 0; }
    w->d = t->data; w->type = t->type; w->cols = cols; w->rows = rows; return 1;
}
static const float *get_vec(const char *name, int n, int optional) {   /* F32 vector (F16/BF16 converted) */
    TInfo *t = find_t(name); if (!t) { if (!optional) errmsg = name; return 0; }
    if ((int)t->ne[0] != n || t->nd != 1) { errmsg = "vector shape"; return 0; }
    if (t->type == T_F32) return (const float *)t->data;
    float *v = alloc((u64)n * 4); if (!v) { errmsg = "out of memory"; return 0; }
    for (int i = 0; i < n; i++) { u16 h = (u16)(t->data[2 * i] | t->data[2 * i + 1] << 8); if (t->type == T_F16) v[i] = h2f_slow(h); else if (t->type == T_BF16) v[i] = bf2f(h); else { errmsg = "vector type"; return 0; } }
    return v;
}
static u64 p2(u64 n) { u64 m = 1; while (m < n) m <<= 1; return m; }
static int cmpkey(Str k, const char *suf) {   /* key == arch "." suf */
    u64 an = 0; while (c.arch[an]) an++;
    if (k.n < an + 1) return 0; for (u64 i = 0; i < an; i++) if (k.s[i] != (u8)c.arch[i]) return 0;
    if (k.s[an] != '.') return 0; Str r = { k.s + an + 1, k.n - an - 1 }; return str_eq(r, suf);
}

const char *qw_load(const u8 *file, u64 size, u8 *mem, u64 memsize, int seq_want) {
    arena = mem; arena_cap = memsize; arena_used = 0; errmsg = 0;
    gbeg = gp = file; gend = file + size; gbad = 0;
    if (size < 24 || file[0] != 'G' || file[1] != 'G' || file[2] != 'U' || file[3] != 'F') return "not a GGUF file";
    gp += 4; u32 ver = (u32)g_u(4); if (ver < 2 || ver > 3) return "GGUF version not 2 or 3";
    ntensors = g_u(8); u64 nkv = g_u(8);
    if (ntensors > 100000 || nkv > 100000) return "bad GGUF header";
    /* pass 1: architecture */
    const u8 *kv0 = gp; c.arch[0] = 0;
    for (u64 i = 0; i < nkv && !gbad; i++) { Str k = g_str(); u32 t = (u32)g_u(4);
        if (str_eq(k, "general.architecture") && t == 8) { Str v = g_str(); if (v.n >= sizeof c.arch) return "architecture name too long"; memcpy(c.arch, v.s, v.n); c.arch[v.n] = 0; }
        else g_skip(t); }
    if (gbad) return "bad GGUF metadata";
    if (str_eq((Str){(const u8 *)c.arch, 5}, "qwen2") && c.arch[5] == 0) { c.is_qwen3 = 0; c.has_qkv_bias = 1; }
    else if (c.arch[0] == 'q' && c.arch[4] == '3' && c.arch[5] == 0 && c.arch[1] == 'w') { c.is_qwen3 = 1; }
    else if (c.arch[0] == 'l' && c.arch[1] == 'l' && c.arch[5] == 0) { c.is_qwen3 = 0; }
    else return "model architecture not supported (qwen2, qwen3 and llama are)";
    /* pass 2: values */
    gp = kv0; u32 align = 32; Str tkmodel = {0, 0}; Str tokarr = {0, 0}, mergearr = {0, 0}, ttarr = {0, 0}; u64 ntoks = 0, nmer = 0, ntt = 0;
    c.hd = 0; c.rope_base = 10000; c.eps = 1e-6f; c.ctx_train = 0;
    for (u64 i = 0; i < nkv && !gbad; i++) { Str k = g_str(); u32 t = (u32)g_u(4);
        if (t == 9 && (str_eq(k, "tokenizer.ggml.tokens") || str_eq(k, "tokenizer.ggml.merges") || str_eq(k, "tokenizer.ggml.token_type"))) {
            const u8 *save = gp; u32 et = (u32)g_u(4); u64 n = g_u(8); Str at = { gp, n };
            if (str_eq(k, "tokenizer.ggml.tokens")) { if (et != 8) return "token list not strings"; tokarr = at; ntoks = n; }
            else if (str_eq(k, "tokenizer.ggml.merges")) { if (et != 8) return "merge list not strings"; mergearr = at; nmer = n; }
            else { if (et != 5 && et != 4) return "token types not int32"; ttarr = at; ntt = n; }
            gp = save; g_skip(t); continue; }
        if (t == 8) { Str v = g_str();
            if (str_eq(k, "general.name")) c.name = v; else if (str_eq(k, "general.size_label")) c.size_label = v;
            else if (str_eq(k, "tokenizer.ggml.model")) tkmodel = v;
            continue; }
        if (t == 9) { g_skip(t); continue; }
        double v = g_num(t);
        if (str_eq(k, "general.alignment")) align = (u32)v;
        else if (cmpkey(k, "block_count")) c.n_layer = (int)v;
        else if (cmpkey(k, "embedding_length")) c.dim = (int)v;
        else if (cmpkey(k, "feed_forward_length")) c.ffn = (int)v;
        else if (cmpkey(k, "attention.head_count")) c.n_head = (int)v;
        else if (cmpkey(k, "attention.head_count_kv")) c.n_kv = (int)v;
        else if (cmpkey(k, "attention.key_length")) c.hd = (int)v;
        else if (cmpkey(k, "attention.layer_norm_rms_epsilon")) c.eps = (float)v;
        else if (cmpkey(k, "rope.freq_base")) c.rope_base = v;
        else if (cmpkey(k, "context_length")) c.ctx_train = (int)v;
        else if (str_eq(k, "tokenizer.ggml.bos_token_id")) bos_id = (int)v;
        else if (str_eq(k, "tokenizer.ggml.eos_token_id")) eos_id = (int)v;
        else if (str_eq(k, "tokenizer.ggml.add_bos_token")) add_bos = (int)v;
    }
    if (gbad) return "bad GGUF metadata";
    if (!c.n_layer || !c.dim || !c.ffn || !c.n_head) return "model shape missing in metadata";
    if (!c.n_kv) c.n_kv = c.n_head;
    if (!c.hd) c.hd = c.dim / c.n_head;
    if (c.n_head % c.n_kv || c.hd % 2 || c.hd > 256) return "head layout not supported";
    if (!ntoks) return "no tokenizer in the GGUF file";
    if (tkmodel.n && !str_eq(tkmodel, "gpt2")) return "tokenizer is not byte-level BPE (gpt2 type), which this program reads";
    /* tensor infos */
    tinfo = alloc(ntensors * sizeof(TInfo)); if (!tinfo) return "out of memory";
    for (u64 i = 0; i < ntensors && !gbad; i++) { TInfo *t = &tinfo[i]; t->name = g_str(); t->nd = (u32)g_u(4); if (t->nd > 4) { gbad = 1; break; }
        for (int d = 0; d < 4; d++) t->ne[d] = 1; for (u32 d = 0; d < t->nd; d++) t->ne[d] = g_u(8); t->type = (u32)g_u(4); t->off = g_u(8); }
    if (gbad) return "bad tensor table";
    if (align == 0 || (align & (align - 1))) return "bad alignment";
    u64 data0 = ((u64)(gp - gbeg) + align - 1) & ~(u64)(align - 1);
    for (u64 i = 0; i < ntensors; i++) { if (data0 + tinfo[i].off > size) return "the file is cut short (it may not have finished downloading)"; tinfo[i].data = gbeg + data0 + tinfo[i].off; }
    /* fp16 table */
    f16tab = alloc(65536 * 4); if (!f16tab) return "out of memory";
    for (u32 h = 0; h < 65536; h++) { f16tab[h] = h2f_slow((u16)h); if (!(h & 8191)) plat_poll(); }
    /* weights */
    TInfo *te = find_t("token_embd.weight"); if (!te) return "token_embd.weight missing";
    c.vocab = (int)te->ne[1];
    if (!get_w("token_embd.weight", c.dim, c.vocab, &tok_emb)) return errmsg;
    if (find_t("output.weight")) { if (!get_w("output.weight", c.dim, c.vocab, &wout)) return errmsg; } else wout = tok_emb;
    if (!(out_norm = get_vec("output_norm.weight", c.dim, 0))) return errmsg;
    L = alloc(sizeof(Layer) * (u64)c.n_layer); if (!L) return "out of memory";
    int qd = c.n_head * c.hd; kv_dim = c.n_kv * c.hd;
    for (int l = 0; l < c.n_layer; l++) { Layer *y = &L[l];
        if (!(y->attn_norm = get_vec(lname(l, "attn_norm.weight"), c.dim, 0))) return errmsg;
        if (!(y->ffn_norm = get_vec(lname(l, "ffn_norm.weight"), c.dim, 0))) return errmsg;
        if (!get_w(lname(l, "attn_q.weight"), c.dim, qd, &y->wq)) return errmsg;
        if (!get_w(lname(l, "attn_k.weight"), c.dim, kv_dim, &y->wk)) return errmsg;
        if (!get_w(lname(l, "attn_v.weight"), c.dim, kv_dim, &y->wv)) return errmsg;
        if (!get_w(lname(l, "attn_output.weight"), qd, c.dim, &y->wo)) return errmsg;
        if (!get_w(lname(l, "ffn_gate.weight"), c.dim, c.ffn, &y->wg)) return errmsg;
        if (!get_w(lname(l, "ffn_up.weight"), c.dim, c.ffn, &y->wu)) return errmsg;
        if (!get_w(lname(l, "ffn_down.weight"), c.ffn, c.dim, &y->wd)) return errmsg;
        y->bq = get_vec(lname(l, "attn_q.bias"), qd, 1); if (errmsg) return errmsg;
        y->bk = get_vec(lname(l, "attn_k.bias"), kv_dim, 1); if (errmsg) return errmsg;
        y->bv = get_vec(lname(l, "attn_v.bias"), kv_dim, 1); if (errmsg) return errmsg;
        y->qn = get_vec(lname(l, "attn_q_norm.weight"), c.hd, 1); if (errmsg) return errmsg;
        y->kn = get_vec(lname(l, "attn_k_norm.weight"), c.hd, 1); if (errmsg) return errmsg;
    }
    /* tokenizer */
    ntok = (int)ntoks; tok = alloc(ntoks * sizeof(Str)); if (!tok) return "out of memory";
    gp = tokarr.s; for (u64 i = 0; i < ntoks; i++) tok[i] = g_str();
    ttype = alloc(ntoks * 4); if (!ttype) return "out of memory";
    if (ntt == ntoks) { for (u64 i = 0; i < ntoks; i++) ttype[i] = (i32)(ttarr.s[4 * i] | ttarr.s[4 * i + 1] << 8 | ttarr.s[4 * i + 2] << 16 | (u32)ttarr.s[4 * i + 3] << 24); }
    else for (u64 i = 0; i < ntoks; i++) ttype[i] = 1;
    thmask = (u32)p2(ntoks * 2) - 1; thash = alloc(((u64)thmask + 1) * 4); if (!thash) return "out of memory";
    for (u32 i = 0; i <= thmask; i++) thash[i] = -1;
    for (int i = 0; i < ntok; i++) { if (!(i & 8191)) plat_poll(); u32 h = hashb(tok[i].s, tok[i].n) & thmask; while (thash[h] >= 0) h = (h + 1) & thmask; thash[h] = i; }
    nmerge = (int)nmer; merge = alloc((nmer + 1) * sizeof(Str)); if (!merge) return "out of memory";
    gp = mergearr.s; for (u64 i = 0; i < nmer; i++) merge[i] = g_str();
    mhmask = (u32)p2(nmer * 2 + 2) - 1; mhash = alloc(((u64)mhmask + 1) * 4); if (!mhash) return "out of memory";
    for (u32 i = 0; i <= mhmask; i++) mhash[i] = -1;
    for (int i = 0; i < nmerge; i++) { if (!(i & 8191)) plat_poll(); u32 h = hashb(merge[i].s, merge[i].n) & mhmask; while (mhash[h] >= 0) h = (h + 1) & mhmask; mhash[h] = i; }
    im_start = tok_lookup((const u8 *)"<|im_start|>", 12); im_end = tok_lookup((const u8 *)"<|im_end|>", 10);
    endoftext = tok_lookup((const u8 *)"<|endoftext|>", 13);
    think_open = tok_lookup((const u8 *)"<think>", 7); think_close = tok_lookup((const u8 *)"</think>", 8);
    { int n = 0; for (int b = 0; b < 256; b++) if ((b >= 33 && b <= 126) || (b >= 161 && b <= 172) || (b >= 174 && b <= 255)) byte2cp[b] = (u16)b; else byte2cp[b] = (u16)(256 + n++);
      for (int i = 0; i < 512; i++) cp2byte_tab[i] = -1; for (int b = 0; b < 256; b++) cp2byte_tab[byte2cp[b]] = (i16)b; }
    /* state */
    c.seq = seq_want; if (c.ctx_train && c.seq > c.ctx_train) c.seq = c.ctx_train;
    int mx = c.dim > qd ? c.dim : qd; if (c.ffn > mx) mx = c.ffn;
    x = alloc(c.dim * 4); xb = alloc((u64)mx * 4); xb2 = alloc(c.dim * 4); hb = alloc(c.ffn * 4); hb2 = alloc(c.ffn * 4);
    q = alloc(qd * 4); kbuf = alloc(kv_dim * 4); vbuf = alloc(kv_dim * 4); att = alloc((u64)c.seq * 4); logits = alloc((u64)c.vocab * 4);
    qx = alloc((u64)mx); dx = alloc((u64)mx / 32 * 4 + 4);
    ropec = alloc(c.hd * 2); ropes = alloc(c.hd * 2); inv_freq = alloc(c.hd * 4);
    kc = alloc((u64)c.n_layer * c.seq * kv_dim * 2); vc = alloc((u64)c.n_layer * c.seq * kv_dim * 2);
    if (!kc || !vc || !logits || !inv_freq) return "out of memory (KV cache)";
    /* inv_freq as llama.cpp: theta = pos * base^(-2i/hd), iterated in float */
    theta_scale = (float)exp_d((double)(-2.0f / c.hd) * log_d((double)(float)c.rope_base));
    info.arch = c.arch; info.name = c.name.s; info.name_len = c.name.n;
    info.n_layer = c.n_layer; info.dim = c.dim; info.ffn = c.ffn; info.n_head = c.n_head; info.n_kv = c.n_kv;
    info.head_dim = c.hd; info.vocab = c.vocab; info.context = c.seq; info.ctx_train = c.ctx_train; info.wtype = (int)L[0].wq.type;
    info.params = 0; for (u64 i = 0; i < ntensors; i++) { u64 p = 1; for (u32 d = 0; d < tinfo[i].nd; d++) p *= tinfo[i].ne[d]; info.params += p; }
    info.is_qwen3 = c.is_qwen3; info.has_chat = im_start >= 0 && im_end >= 0;
    info.im_start = im_start; info.im_end = im_end; info.eos = eos_id; info.endoftext = endoftext;
    info.think_open = think_open; info.think_close = think_close; info.bos = bos_id; info.add_bos = add_bos;
    return 0;
}

/* ---------------- kernels ---------------- */
static void quant_q8(const float *v, int n) {   /* llama.cpp quantize_row_q8_0 (reference) */
    for (int b = 0; b < n / 32; b++) { const float *p = v + b * 32; float amax = 0;
        for (int j = 0; j < 32; j++) { float a = p[j] < 0 ? -p[j] : p[j]; if (a > amax) amax = a; }
        float d = amax / 127.0f, id = d != 0.0f ? 1.0f / d : 0.0f;
        for (int j = 0; j < 32; j++) { float t = p[j] * id, a = t < 0 ? -t : t; int r = (int)a; if (a - (float)r >= 0.5f) r++;   /* roundf */
            qx[b * 32 + j] = (i8)(t < 0 ? -r : r); }
        u16 h = f2h(d); dx[b] = f16tab[h]; }
}
static float dot_q8_0(const u8 *w, int nb) {
    float s = 0; const i8 *xq = qx;
    for (int b = 0; b < nb; b++, w += 34, xq += 32) {
        long si = 0;
#ifdef DOT_SWAR
        /* weights are at w+2 (2-byte aligned): read as 16-bit words; activations 8-byte aligned */
        const u16 *w16 = (const u16 *)(w + 2); const u64 *x64 = (const u64 *)xq;
        for (int j = 0; j < 4; j++) {
#ifdef UNALIGNED_LD
            u64 a; __asm__("ld %0, 0(%1)" : "=r"(a) : "r"(w16 + 4 * j)); u64 b = x64[j];
#else
            u64 a = (u64)w16[4 * j] | (u64)w16[4 * j + 1] << 16 | (u64)w16[4 * j + 2] << 32 | (u64)w16[4 * j + 3] << 48, b = x64[j];
#endif
            si += (long)((i64)(a << 56) >> 56) * ((i64)(b << 56) >> 56);
            si += (long)((i64)(a << 48) >> 56) * ((i64)(b << 48) >> 56);
            si += (long)((i64)(a << 40) >> 56) * ((i64)(b << 40) >> 56);
            si += (long)((i64)(a << 32) >> 56) * ((i64)(b << 32) >> 56);
            si += (long)((i64)(a << 24) >> 56) * ((i64)(b << 24) >> 56);
            si += (long)((i64)(a << 16) >> 56) * ((i64)(b << 16) >> 56);
            si += (long)((i64)(a << 8) >> 56) * ((i64)(b << 8) >> 56);
            si += (long)((i64)a >> 56) * ((i64)b >> 56);
        }
#else
        const i8 *wq = (const i8 *)(w + 2);
        for (int j = 0; j < 32; j += 4) si += wq[j] * xq[j] + wq[j + 1] * xq[j + 1] + wq[j + 2] * xq[j + 2] + wq[j + 3] * xq[j + 3];
#endif
        s += (float)si * (H2F(w) * dx[b]);
    }
    return s;
}
static float dot_q4_0(const u8 *w, int nb) {
    float s = 0; const i8 *xq = qx;
    for (int b = 0; b < nb; b++, w += 18, xq += 32) { const u8 *qs = w + 2; int si = 0;
        for (int j = 0; j < 16; j++) si += ((int)(qs[j] & 15) - 8) * xq[j] + ((int)(qs[j] >> 4) - 8) * xq[j + 16];
        s += (float)si * (H2F(w) * dx[b]); }
    return s;
}
/* out[r] = W[r,:] . in ; in already quantized into qx/dx for Q types */
static void matmul(float *out, const W *w, const float *in) {
    int nb = w->cols / 32;
    if (w->type == T_Q8_0 || w->type == T_Q4_0) quant_q8(in, w->cols);
    for (int r = 0; r < w->rows; r++) {
        const u8 *row = w->d + w->rowbytes * r; float s = 0;
        switch (w->type) {
        case T_Q8_0: s = dot_q8_0(row, nb); break;
        case T_Q4_0: s = dot_q4_0(row, nb); break;
        case T_F32: { const float *f = (const float *)row; for (int j = 0; j < w->cols; j++) s += f[j] * in[j]; } break;
        case T_F16: for (int j = 0; j < w->cols; j++) s += H2F(row + 2 * j) * in[j]; break;
        case T_BF16: for (int j = 0; j < w->cols; j++) s += bf2f((u16)(row[2 * j] | row[2 * j + 1] << 8)) * in[j]; break;
        }
        out[r] = s;
    }
}
static void embed_row(float *o, const W *w, int t) {
    const u8 *row = w->d + w->rowbytes * t;
    for (int b = 0; b < w->cols / 32 || (w->type != T_Q8_0 && w->type != T_Q4_0 && b == 0); b++) {
        if (w->type == T_Q8_0) { float d = H2F(row + 34 * b); const i8 *qs = (const i8 *)(row + 34 * b + 2); for (int j = 0; j < 32; j++) o[b * 32 + j] = d * qs[j]; }
        else if (w->type == T_Q4_0) { float d = H2F(row + 18 * b); const u8 *qs = row + 18 * b + 2; for (int j = 0; j < 16; j++) { o[b * 32 + j] = d * ((int)(qs[j] & 15) - 8); o[b * 32 + j + 16] = d * ((int)(qs[j] >> 4) - 8); } }
        else { for (int j = 0; j < w->cols; j++) o[j] = w->type == T_F32 ? ((const float *)row)[j] : w->type == T_F16 ? H2F(row + 2 * j) : bf2f((u16)(row[2 * j] | row[2 * j + 1] << 8)); return; }
    }
}
static void rmsnorm(float *o, const float *in, const float *w, int n) {   /* as ggml: sum of squares in double */
    double ss = 0; for (int i = 0; i < n; i++) ss += (double)(in[i] * in[i]);
    float mean = (float)(ss / n);
    float sc = 1.0f / sqrtf_(mean + c.eps);
    for (int i = 0; i < n; i++) o[i] = in[i] * sc * w[i];
}
static void softmax(float *v, int n) {
    float m = v[0]; for (int i = 1; i < n; i++) if (v[i] > m) m = v[i];
    double s = 0; for (int i = 0; i < n; i++) { v[i] = expf_acc(v[i] - m); s += (double)v[i]; }
    float is = (float)(1.0 / s); for (int i = 0; i < n; i++) v[i] *= is;
}
static void rope(float *v, int nh, int pos) {
    int h2 = c.hd / 2;
    for (int h = 0; h < nh; h++) { float *p = v + h * c.hd;
        for (int i = 0; i < h2; i++) { float co = ((float *)ropec)[i], si = ((float *)ropes)[i];
            float a = p[i], b = p[i + h2]; p[i] = a * co - b * si; p[i + h2] = a * si + b * co; } }
}

#ifndef QCONV
#define QCONV(v) (v)
#endif
#ifndef ACONV
#define ACONV(v) (v)   /* llama.cpp keeps the softmax result in f32 */
#endif
#ifndef KVHOOK
#define KVHOOK
#endif
u64 qw_flops;   /* MACs of the last forward */
static int skip_logits;
static float *forward(int token, int pos) {
    int dim = c.dim, hd = c.hd, qd = c.n_head * hd, grp = c.n_head / c.n_kv;
    embed_row(x, &tok_emb, token);
    { float th = (float)pos; for (int i = 0; i < hd / 2; i++) { double s, co; sincos_d((double)th, &s, &co); ((float *)ropec)[i] = (float)co; ((float *)ropes)[i] = (float)s; th *= theta_scale; } }
    float scale = 1.0f / sqrtf_((float)hd);
    for (int l = 0; l < c.n_layer; l++) { Layer *y = &L[l];
        plat_poll();
        rmsnorm(xb, x, y->attn_norm, dim);
        matmul(q, &y->wq, xb);
        /* same quantized input for K and V */
        matmul(kbuf, &y->wk, xb); matmul(vbuf, &y->wv, xb);
        if (y->bq) for (int i = 0; i < qd; i++) q[i] += y->bq[i];
        if (y->bk) for (int i = 0; i < kv_dim; i++) kbuf[i] += y->bk[i];
        if (y->bv) for (int i = 0; i < kv_dim; i++) vbuf[i] += y->bv[i];
        if (y->qn) for (int h = 0; h < c.n_head; h++) rmsnorm(q + h * hd, q + h * hd, y->qn, hd);
        if (y->kn) for (int h = 0; h < c.n_kv; h++) rmsnorm(kbuf + h * hd, kbuf + h * hd, y->kn, hd);
        rope(q, c.n_head, pos); rope(kbuf, c.n_kv, pos);
        u16 *kl = kc + ((u64)l * c.seq + pos) * kv_dim, *vl = vc + ((u64)l * c.seq + pos) * kv_dim;
        for (int i = 0; i < kv_dim; i++) { kl[i] = f2h(kbuf[i]); vl[i] = f2h(vbuf[i]); KVHOOK }
        for (int h = 0; h < c.n_head; h++) {
            float qh[256]; for (int i = 0; i < hd; i++) qh[i] = QCONV(q[h * hd + i]);   /* q to fp16 as ggml */
            int kvh = h / grp;
            for (int t = 0; t <= pos; t++) { const u16 *kt = kc + ((u64)l * c.seq + t) * kv_dim + kvh * hd; double s = 0;
                for (int i = 0; i < hd; i++) s += (double)(qh[i] * f16tab[kt[i]]); att[t] = (float)s * scale; }
            softmax(att, pos + 1);
            for (int t = 0; t <= pos; t++) att[t] = ACONV(att[t]);
            float *o = xb + h * hd; double od[256]; for (int i = 0; i < hd; i++) od[i] = 0;
            for (int t = 0; t <= pos; t++) { const u16 *vt = vc + ((u64)l * c.seq + t) * kv_dim + kvh * hd; float a = att[t];
                for (int i = 0; i < hd; i++) od[i] += (double)(f16tab[vt[i]] * a); }
            for (int i = 0; i < hd; i++) o[i] = (float)od[i];
        }
        matmul(xb2, &y->wo, xb);
        for (int i = 0; i < dim; i++) x[i] += xb2[i];
        rmsnorm(xb, x, y->ffn_norm, dim);
        matmul(hb, &y->wg, xb); matmul(hb2, &y->wu, xb);
        for (int i = 0; i < c.ffn; i++) { float g = hb[i]; hb[i] = g / (1.0f + expf_acc(-g)) * hb2[i]; }        matmul(xb2, &y->wd, hb);
        for (int i = 0; i < dim; i++) x[i] += xb2[i];
    }
    if (skip_logits) return 0;
    rmsnorm(x, x, out_norm, dim);
    matmul(logits, &wout, x);
    return logits;
}

/* ---------------- tokenizer: encode ---------------- */
static int utf8_dec(const u8 *s, int n, int *len) {
    u8 b = s[0];
    if (b < 0x80) { *len = 1; return b; }
    int l = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1; if (l > n) l = 1;
    int cp = l == 2 ? b & 31 : l == 3 ? b & 15 : l == 4 ? b & 7 : b;
    for (int i = 1; i < l; i++) { if ((s[i] & 0xC0) != 0x80) { *len = 1; return b; } cp = (cp << 6) | (s[i] & 63); }
    *len = l; return cp;
}
enum { CL_L = 1, CL_N = 2, CL_S = 3, CL_P = 4 };
static int cls(int cp) {
    if (cp < 0x80) { if ((cp | 32) >= 'a' && (cp | 32) <= 'z') return CL_L; if (cp >= '0' && cp <= '9') return CL_N;
        if (cp == ' ' || (cp >= 9 && cp <= 13)) return CL_S; return CL_P; }
    if (cp == 0x85 || cp == 0xA0 || cp == 0x1680 || (cp >= 0x2000 && cp <= 0x200A) || cp == 0x2028 || cp == 0x2029 || cp == 0x202F || cp == 0x205F || cp == 0x3000) return CL_S;
    if (cp == 0xAA || cp == 0xB5 || cp == 0xBA) return CL_L;
    if (cp == 0xB2 || cp == 0xB3 || cp == 0xB9 || (cp >= 0xBC && cp <= 0xBE)) return CL_N;
    if (cp < 0xC0 || cp == 0xD7 || cp == 0xF7) return CL_P;
    if ((cp >= 0x2000 && cp <= 0x2BFF) || (cp >= 0x3000 && cp <= 0x303F) || (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF01 && cp <= 0xFF0F) ||
        (cp >= 0xFF1A && cp <= 0xFF20) || (cp >= 0xFF3B && cp <= 0xFF40) || (cp >= 0xFF5B && cp <= 0xFF65) || (cp >= 0x1F000 && cp <= 0x1FAFF)) return CL_P;
    if ((cp >= 0xFF10 && cp <= 0xFF19) || (cp >= 0x660 && cp <= 0x669) || (cp >= 0x966 && cp <= 0x96F)) return CL_N;
    if (cp >= 0x300 && cp <= 0x36F) return CL_P;   /* combining marks are \p{M}: neither L nor N */
    return CL_L;
}
static int bpe_word(const u8 *w, int wn, int *out, int max) {   /* bytes of one pre-token -> ids */
    static u8 mapped[1024]; static int sym_off[512], sym_len[512];
    int mn = 0, ns = 0;
    for (int i = 0; i < wn; i++) { u16 cp = byte2cp[w[i]]; if (mn + 2 > (int)sizeof mapped || ns >= 512) return -1; sym_off[ns] = mn;
        if (cp < 0x80) mapped[mn++] = (u8)cp; else { mapped[mn++] = (u8)(0xC0 | (cp >> 6)); mapped[mn++] = (u8)(0x80 | (cp & 63)); }
        sym_len[ns] = mn - sym_off[ns]; ns++; }
    for (;;) { int best = -1, bi = -1;
        for (int i = 0; i + 1 < ns; i++) { int r = merge_rank(mapped + sym_off[i], sym_len[i], mapped + sym_off[i + 1], sym_len[i + 1]); if (r >= 0 && (best < 0 || r < best)) { best = r; bi = i; } }
        if (bi < 0) break;
        sym_len[bi] += sym_len[bi + 1]; for (int i = bi + 1; i + 1 < ns; i++) { sym_off[i] = sym_off[i + 1]; sym_len[i] = sym_len[i + 1]; } ns--; }
    int n = 0;
    for (int i = 0; i < ns; i++) { int id = tok_lookup(mapped + sym_off[i], sym_len[i]);
        if (id >= 0) { if (n >= max) return -1; out[n++] = id; }
        else { /* byte fallback: one token per mapped char */ for (int k = 0; k < sym_len[i];) { int l = (mapped[sym_off[i] + k] & 0x80) ? 2 : 1; int b = tok_lookup(mapped + sym_off[i] + k, l); if (b < 0 || n >= max) return -1; out[n++] = b; k += l; } } }
    return n;
}
int qw_encode(const char *text, int tn, int *out, int max) {   /* qwen2 pre-tokenizer + BPE, plain text (no special tokens) */
    static int cps[4096], cpo[4097]; int n = 0, o = 0; const u8 *s = (const u8 *)text;
    while (o < tn && n < 4096) { int l; cps[n] = utf8_dec(s + o, tn - o, &l); cpo[n++] = o; o += l; } cpo[n] = o;
    int i = 0, cnt = 0;
    while (i < n) {
        int j = i, cp = cps[i], k = cls(cp);
        /* 1: contractions */
        if (cp == '\'' && i + 1 < n) { int a = cps[i + 1] | 32, b = i + 2 < n ? cps[i + 2] | 32 : 0;
            if (a == 's' || a == 't' || a == 'm' || a == 'd') j = i + 2;
            else if ((a == 'r' && b == 'e') || (a == 'v' && b == 'e') || (a == 'l' && b == 'l')) j = i + 3; }
        if (j == i) {
            /* 2: [^\r\n\p{L}\p{N}]?\p{L}+ */
            if (k == CL_L) { j = i + 1; while (j < n && cls(cps[j]) == CL_L) j++; }
            else if (cp != '\r' && cp != '\n' && k != CL_N && i + 1 < n && cls(cps[i + 1]) == CL_L) { j = i + 2; while (j < n && cls(cps[j]) == CL_L) j++; }
            /* 3: \p{N} */
            else if (k == CL_N) j = i + 1;
            /* 4: ' ?[^\s\p{L}\p{N}]+[\r\n]*' */
            else if ((k == CL_P) || (cp == ' ' && i + 1 < n && cls(cps[i + 1]) == CL_P)) { j = cp == ' ' ? i + 1 : i; while (j < n && cls(cps[j]) == CL_P) j++; while (j < n && (cps[j] == '\r' || cps[j] == '\n')) j++; }
            else { /* whitespace alternatives */
                int e = i; while (e < n && cls(cps[e]) == CL_S) e++;
                int last_nl = -1; for (int t = i; t < e; t++) if (cps[t] == '\r' || cps[t] == '\n') last_nl = t;
                if (last_nl >= 0) j = last_nl + 1;               /* 5: \s*[\r\n]+ */
                else if (e == n) j = e;                           /* 6: \s+(?!\S) at end */
                else if (e - i >= 2) j = e - 1;                    /* 6: leave one space for the next word */
                else j = e;                                       /* 7: \s+ */
            }
        }
        int r = bpe_word(s + cpo[i], cpo[j] - cpo[i], out + cnt, max - cnt); if (r < 0) return -1; cnt += r; i = j;
    }
    return cnt;
}

/* ---------------- decode ---------------- */

/* ---------------- decode ---------------- */
int qw_piece(int id, u8 *out, int max) {
    if (id < 0 || id >= ntok) return 0;
    if (ttype[id] == 3 || ttype[id] == 4) return 0;   /* control / user-defined specials not shown */
    const u8 *p = tok[id].s; int n = (int)tok[id].n, k = 0;
    for (int o = 0; o < n && k < max;) { int l; int cp = utf8_dec(p + o, n - o, &l); o += l; if (cp < 512 && cp2byte_tab[cp] >= 0) out[k++] = (u8)cp2byte_tab[cp]; }
    return k;
}
int qw_is_stop(int id) { return id == im_end || id == eos_id || id == endoftext; }

/* ---------------- sampling ---------------- */
static int argmax(const float *v, int n) { int m = 0; for (int i = 1; i < n; i++) if (v[i] > v[m]) m = i; return m; }
static u64 rng = 42;
void qw_seed(u64 s) { rng = s ? s : 42; }
static u32 rnd(void) { rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27; return (u32)((rng * 0x2545F4914F6CDD1Dull) >> 32); }
static int *cand; static float *cprob;
int qw_sample(float *lg, float temp) {
    if (temp <= 0) return argmax(lg, c.vocab);
    if (!cand) { cand = alloc((u64)c.vocab * 4); cprob = alloc((u64)c.vocab * 4); if (!cand || !cprob) return argmax(lg, c.vocab); }
    const float topp = 0.9f;
    for (int i = 0; i < c.vocab; i++) lg[i] /= temp;
    softmax(lg, c.vocab);
    float cut = (1.0f - topp) / (c.vocab - 1); int nc = 0;
    for (int i = 0; i < c.vocab; i++) if (lg[i] >= cut) { cand[nc] = i; cprob[nc++] = lg[i]; }
    for (int i = 1; i < nc && i < 2000; i++) { float p = cprob[i]; int id = cand[i], j = i - 1; while (j >= 0 && cprob[j] < p) { cprob[j + 1] = cprob[j]; cand[j + 1] = cand[j]; j--; } cprob[j + 1] = p; cand[j + 1] = id; }
    float cum = 0; int last = nc - 1; for (int i = 0; i < nc; i++) { cum += cprob[i]; if (cum > topp) { last = i; break; } }
    float r = (rnd() >> 8) / 16777216.0f * cum, a = 0; for (int i = 0; i <= last; i++) { a += cprob[i]; if (r < a) return cand[i]; }
    return cand[last];
}

/* ---------------- running ---------------- */
static int pos;
void qw_reset(void) { pos = 0; }
int qw_pos(void) { return pos; }
float *qw_step(int token, int want_logits) {
    if (pos >= c.seq || token < 0 || token >= c.vocab) return 0;
    skip_logits = !want_logits; float *r = forward(token, pos++); skip_logits = 0; return r;
}
const QwInfo *qw_info(void) { info.work_bytes = arena_used; return &info; }

#ifdef QW_HOST
/* host checks (tests/k230chat): greedy run of given ids; teacher-forced argmax */
int qw_run_ids(const int *ids, int n, int steps, int *gen, float *first_logits) {
    qw_reset(); for (int i = 0; i < n; i++) qw_step(ids[i], i == n - 1);
    if (first_logits) for (int i = 0; i < c.vocab; i++) first_logits[i] = logits[i];
    int g = 0;
    for (; g < steps; g++) { int t = argmax(logits, c.vocab); gen[g] = t; if (g + 1 < steps) qw_step(t, 1); }
    qw_reset(); return g;
}
int qw_run_tf(const int *ids, int n, int np, int *am) {
    qw_reset(); int k = 0;
    for (int i = 0; i < n; i++) { qw_step(ids[i], i >= np - 1); if (i >= np - 1) am[k++] = argmax(logits, c.vocab); }
    qw_reset(); return k;
}
#endif
