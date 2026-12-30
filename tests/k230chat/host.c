/* host.c - the v0.7 chat engine (k230/chat/engine.c) on the build computer,
 * for checks against llama.cpp and against the bare-metal app.
 *   host MODEL.gguf --vocabtest FILE.inp    token ids of each test text (llama.cpp's format)
 *   host MODEL.gguf --ids 1,2,3 N [LOGITS]  greedy: N tokens after the prompt ids
 *   host MODEL.gguf --tf PROMPT GEN         next-token choice after each forced token
 *   host MODEL.gguf --encode TEXT           ids of TEXT */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include "engine.h"
int qw_run_ids(const int *ids, int n, int steps, int *gen, float *first_logits);
int qw_run_tf(const int *ids, int n, int np, int *am);
void plat_poll(void) {}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static int parse_ids(char *s, int *out) { int n = 0; while (*s) { out[n++] = (int)strtol(s, &s, 10); if (*s == ',') s++; } return n; }
int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: see host.c\n"); return 2; }
    int fd = open(argv[1], O_RDONLY); if (fd < 0) { perror(argv[1]); return 1; }
    struct stat st; fstat(fd, &st);
    const u8 *m = mmap(0, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    u64 asz = 268435456ull; u8 *ar = calloc(1, asz);
    const char *e = qw_load(m, (u64)st.st_size, ar, asz, 1024);
    if (e) { printf("load error: %s\n", e); return 1; }
    const QwInfo *mi = qw_info();
    static int ids[8192], gen[8192], am[8192], ref[8192];
    if (!strcmp(argv[2], "--vocabtest") && argc > 3) {
        FILE *f = fopen(argv[3], "rb"); static char buf[1 << 20]; size_t n = fread(buf, 1, sizeof buf - 1, f); buf[n] = 0;
        const char *sep = "\n__ggml_vocab_test__\n"; char *p = buf;
        for (;;) { char *q = strstr(p, sep); if (!q) break; *q = 0; int r = qw_encode(p, (int)strlen(p), ids, 8192);
            for (int i = 0; i < r; i++) printf(" %d", ids[i]); printf("\n"); p = q + strlen(sep); }
        return 0;
    }
    if (!strcmp(argv[2], "--encode") && argc > 3) { int r = qw_encode(argv[3], (int)strlen(argv[3]), ids, 8192); for (int i = 0; i < r; i++) printf("%s%d", i ? " " : "", ids[i]); printf("\n"); return 0; }
    if (!strcmp(argv[2], "--ids") && argc > 4) {
        int n = parse_ids(argv[3], ids), steps = atoi(argv[4]); float *lg = malloc((size_t)mi->vocab * 4);
        double t0 = now(); int g = qw_run_ids(ids, n, steps, gen, lg); double t1 = now();
        printf("gen"); for (int i = 0; i < g; i++) printf(" %d", gen[i]); printf("\n");
        fprintf(stderr, "host time %.2f s\n", t1 - t0);
        if (argc > 5) { FILE *f = fopen(argv[5], "wb"); fwrite(lg, 4, (size_t)mi->vocab, f); fclose(f); }
        return 0;
    }
    if (!strcmp(argv[2], "--tf") && argc > 4) {
        int np = parse_ids(argv[3], ids), ng = parse_ids(argv[4], ref);
        for (int i = 0; i < ng; i++) ids[np + i] = ref[i];
        int k = qw_run_tf(ids, np + ng - 1, np, am), agree = 0;
        for (int i = 0; i < k && i < ng; i++) agree += am[i] == ref[i];
        printf("agree %d of %d\n", agree, k < ng ? k : ng);
        return 0;
    }
    fprintf(stderr, "unknown mode\n"); return 2;
}
