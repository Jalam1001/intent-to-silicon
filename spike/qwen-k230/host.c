/* host.c - run qwen.c on the build computer (Linux), for reference checks.
 *   host MODEL.gguf                 console: lines from stdin (same commands as bare metal)
 *   host MODEL.gguf --vocabtest INP print token ids of each test in a llama.cpp .inp file */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
typedef unsigned long long u64;
const char *qw_load(const unsigned char *file, u64 size, unsigned char *mem, u64 memsize, int seq);
int qw_encode(const char *text, int tn, int *out, int max);
void qw_info(void); void qw_flush(void); int qw_chat(const char *msg, int raw); void qw_reset(void); void qw_tokens(const char *s); void qw_logits(const char *s);
extern float qw_temp, qw_topp; extern int qw_show_ids, qw_max_new;
void plat_write(const char *s, u64 n) { fwrite(s, 1, n, stdout); fflush(stdout); }
u64 plat_ticks(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (u64)t.tv_sec * 1000000000ull + t.tv_nsec; }
u64 plat_freq(void) { return 1000000000ull; }
void console_line(char *line);
int qw_run_tf(const int *ids, int n, int np, int *am); int qw_run_ids(const int *ids, int n, int steps, int *gen, float *first_logits); int qw_vocab(void);
int main(int argc, char **argv) {
    int fd = open(argv[1], O_RDONLY); if (fd < 0) { perror(argv[1]); return 1; }
    struct stat st; fstat(fd, &st);
    unsigned char *m = mmap(0, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    u64 asz = 1200ull << 20; unsigned char *ar = malloc(asz);
    const char *e = qw_load(m, st.st_size, ar, asz, 1024);
    if (e) { printf("load error: %s\n", e); return 1; }
    if (argc > 3 && !strcmp(argv[2], "--vocabtest")) {
        FILE *f = fopen(argv[3], "rb"); static char buf[1 << 20]; size_t n = fread(buf, 1, sizeof buf - 1, f); buf[n] = 0;
        const char *sep = "\n__ggml_vocab_test__\n"; char *p = buf;
        for (;;) { char *q = strstr(p, sep); if (!q) break; *q = 0; static int ids[8192]; int r = qw_encode(p, (int)strlen(p), ids, 8192);
            for (int i = 0; i < r; i++) printf(" %d", ids[i]); printf("\n"); p = q + strlen(sep); }
        return 0;
    }
    if (argc > 4 && !strcmp(argv[2], "--ids")) {   /* --ids 1,2,3 N LOGITS.f32 */
        static int ids[8192], gen[4096]; int n = 0; for (char *p = argv[3]; *p;) { ids[n++] = (int)strtol(p, &p, 10); if (*p == ',') p++; }
        int steps = atoi(argv[4]); int nv = qw_vocab(); float *lg = malloc(nv * 4);
        u64 t0 = plat_ticks(); int g = qw_run_ids(ids, n, steps, gen, lg); u64 t1 = plat_ticks();
        printf("gen"); for (int i = 0; i < g; i++) printf(" %d", gen[i]); printf("\n");
        fprintf(stderr, "host time %.2f s\n", (t1 - t0) / 1e9);
        if (argc > 5) { FILE *f = fopen(argv[5], "wb"); fwrite(lg, 4, nv, f); fclose(f); }
        return 0;
    }
    if (argc > 4 && !strcmp(argv[2], "--tf")) {   /* --tf PROMPT_IDS GEN_IDS : teacher-forced next-token agreement */
        static int ids[8192], am[8192], ref[8192]; int n = 0, np, ng = 0;
        for (char *p = argv[3]; *p;) { ids[n++] = (int)strtol(p, &p, 10); if (*p == ',') p++; } np = n;
        for (char *p = argv[4]; *p;) { ref[ng] = (int)strtol(p, &p, 10); ids[n++] = ref[ng++]; if (*p == ',') p++; }
        int k = qw_run_tf(ids, n - 1, np, am); int agree = 0;
        for (int i = 0; i < k && i < ng; i++) agree += am[i] == ref[i];
        printf("teacher-forced next-token agreement with llama.cpp: %d of %d\n", agree, k < ng ? k : ng);
        return 0;
    }
    qw_info();
    char line[4096];
    while (fgets(line, sizeof line, stdin)) { size_t l = strlen(line); while (l && (line[l - 1] == '\n' || line[l - 1] == '\r')) line[--l] = 0; console_line(line); }
    return 0;
}
