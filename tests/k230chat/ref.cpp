// ref.cpp - llama.cpp reference: greedy decode, one token per call (as the bare-metal engine).
//   ref MODEL.gguf "PROMPT with <|im_start|> specials, \n escapes" N [LOGITS.f32 [batch]]
//   batch: whole prompt in one call with 4 threads (llama.cpp's usual way), to see llama.cpp against itself
#include "llama.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
int main(int argc, char **argv) {
    std::string pr; for (const char *p = argv[2]; *p; p++) { if (p[0] == '\\' && p[1] == 'n') { pr += '\n'; p++; } else pr += *p; }
    int steps = atoi(argv[3]); bool batch = argc > 5 && !strcmp(argv[5], "batch");
    llama_backend_init();
    auto mp = llama_model_default_params(); mp.n_gpu_layers = 0;
    llama_model *m = llama_model_load_from_file(argv[1], mp); if (!m) return 1;
    const llama_vocab *v = llama_model_get_vocab(m);
    auto cp = llama_context_default_params(); cp.n_ctx = 1024; cp.n_batch = batch ? 512 : 1; cp.n_ubatch = batch ? 512 : 1; cp.n_threads = batch ? 4 : 1; cp.n_threads_batch = batch ? 4 : 1;
    cp.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_DISABLED;
    llama_context *ctx = llama_init_from_model(m, cp);
    std::vector<llama_token> t(4096); int n = llama_tokenize(v, pr.c_str(), pr.size(), t.data(), t.size(), true, true); t.resize(n);
    printf("prompt"); for (auto x : t) printf(" %d", x); printf("\n");
    if (batch) { llama_batch b = llama_batch_get_one(t.data(), n); if (llama_decode(ctx, b)) return 2; }
    else for (int i = 0; i < n; i++) { llama_token tk = t[i]; llama_batch b = llama_batch_get_one(&tk, 1); if (llama_decode(ctx, b)) return 2; }
    int nv = llama_vocab_n_tokens(v);
    float *lg = llama_get_logits_ith(ctx, -1);
    if (argc > 4) { FILE *f = fopen(argv[4], "wb"); fwrite(lg, 4, nv, f); fclose(f); }
    printf("gen");
    for (int s = 0; s < steps; s++) {
        lg = llama_get_logits_ith(ctx, -1); int best = 0; for (int i = 1; i < nv; i++) if (lg[i] > lg[best]) best = i;
        printf(" %d", best); fflush(stdout);
        if (s + 1 < steps) { llama_token tk = best; llama_batch b = llama_batch_get_one(&tk, 1); if (llama_decode(ctx, b)) return 3; }
    }
    printf("\n");
    return 0;
}
