/* engine.h - interface of the v0.7 inference engine (engine.c). */
#ifndef I2S_ENGINE_H
#define I2S_ENGINE_H
typedef unsigned char u8; typedef signed char i8; typedef unsigned short u16;
typedef unsigned int u32; typedef int i32; typedef unsigned long long u64; typedef long long i64;

typedef struct {
    const char *arch;            /* "qwen2", "qwen3" or "llama" */
    const u8 *name; u64 name_len;  /* general.name from the file (may be empty) */
    int n_layer, dim, ffn, n_head, n_kv, head_dim, vocab, context, ctx_train;
    int wtype;                   /* GGUF type of the attention weights: 8 Q8_0, 2 Q4_0, 1 F16, 0 F32 */
    u64 params;                  /* number of weights in the file */
    u64 work_bytes;              /* working memory used after loading */
    int is_qwen3, has_chat;      /* has_chat: the ChatML tokens <|im_start|> and <|im_end|> exist */
    int im_start, im_end, eos, endoftext, think_open, think_close, bos, add_bos;
} QwInfo;

/* Load a GGUF file that is already in memory. Returns 0, or a message saying
 * why the file cannot be used. mem/memsize: working memory for the engine. */
const char *qw_load(const u8 *file, u64 size, u8 *mem, u64 memsize, int context);
const QwInfo *qw_info(void);
/* Encode plain text (special tokens are not recognised in it). Returns the
 * number of ids, or -1 if out has no room. */
int qw_encode(const char *text, int len, int *out, int max);
/* Run one token at the next position. want_logits = 0 skips the output layer
 * (prompt tokens before the last). Returns the next-token logits or 0. */
float *qw_step(int token, int want_logits);
int qw_pos(void);
void qw_reset(void);
/* Choose the next token from the logits: greedy when temp <= 0, else
 * temperature + top-p (0.9) sampling. */
int qw_sample(float *logits, float temp);
void qw_seed(u64 seed);
/* The bytes a token stands for (UTF-8 text, possibly part of a character).
 * Control tokens give 0 bytes. */
int qw_piece(int id, u8 *out, int max);
int qw_is_stop(int id);

/* provided by the platform */
void plat_poll(void);
#endif
