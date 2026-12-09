// Temporary diagnostics: each ARM Q4_0 kernel of a CPU backend library against that library's own generic C version.
#include <dlfcn.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
typedef void (*kernel)(int, float *, size_t, const void *, const void *, int, int);
typedef void (*quant)(const float *, void *, int64_t);
static void * get(void * h, const char * n) { void * p = dlsym(h, n); if (!p) { printf("  no symbol %s\n", n); } return p; }
static void compare(const char * name, const std::vector<float> & a, const std::vector<float> & b) {
    double worst = 0, big = 0; size_t at = 0;
    for (size_t i = 0; i < a.size(); i++) { double d = fabs(a[i] - b[i]); big = fmax(big, fabs(b[i])); if (d > worst) { worst = d; at = i; } }
    printf("  %-28s worst %.6g at %zu (largest value %.6g) %s\n", name, worst, at, big, worst > 1e-3 * big ? "WRONG" : "ok");
}
int main(int, char ** argv) {
    void * h = dlopen(argv[1], RTLD_NOW);
    if (!h) { printf("%s\n", dlerror()); return 1; }
    const int K = 288, nb = K / 32, cols = 32;
    srand(1);
    // block_q4_0x4: 4 fp16 scales and 64 bytes. block_q8_0: 1 fp16 and 32 bytes. block_q8_0x4: 4 fp16 and 128 bytes.
    std::vector<unsigned char> w(72 * nb * (cols / 4));
    for (size_t i = 0; i < w.size(); i += 72) {
        for (int j = 0; j < 4; j++) { unsigned short d = 0x3000 + rand() % 0x1000; memcpy(&w[i + 2 * j], &d, 2); }
        for (int j = 0; j < 64; j++) w[i + 8 + j] = rand() & 0xff;
    }
    for (const char * size : {"4x4", "4x8"}) {
        char n[128], g[128];
        snprintf(n, 128, "ggml_gemv_q4_0_%s_q8_0", size); snprintf(g, 128, "%s_generic", n);
        kernel f = (kernel) get(h, n), fg = (kernel) get(h, g);
        std::vector<unsigned char> a(34 * nb);
        for (size_t i = 0; i < a.size(); i += 34) { unsigned short d = 0x3000 + rand() % 0x1000; memcpy(&a[i], &d, 2); for (int j = 0; j < 32; j++) a[i + 2 + j] = rand() % 255 - 127; }
        if (f && fg) { std::vector<float> x(cols), y(cols); f(K, x.data(), 0, w.data(), a.data(), 1, cols); fg(K, y.data(), 0, w.data(), a.data(), 1, cols); compare(n, x, y); }
        snprintf(n, 128, "ggml_gemm_q4_0_%s_q8_0", size); snprintf(g, 128, "%s_generic", n);
        f = (kernel) get(h, n); fg = (kernel) get(h, g);
        for (int nr : {4, 8, 12, 16, 20, 32}) {
            std::vector<unsigned char> m(136 * nb * (nr / 4));
            for (size_t i = 0; i < m.size(); i += 136) { for (int j = 0; j < 4; j++) { unsigned short d = 0x3000 + rand() % 0x1000; memcpy(&m[i + 2 * j], &d, 2); } for (int j = 0; j < 128; j++) m[i + 8 + j] = rand() % 255 - 127; }
            if (f && fg) { std::vector<float> x(cols * nr), y(cols * nr); f(K, x.data(), cols, w.data(), m.data(), nr, cols); fg(K, y.data(), cols, w.data(), m.data(), nr, cols); char l[64]; snprintf(l, 64, "%s nr=%d", n + 5, nr); compare(l, x, y); }
        }
        snprintf(n, 128, "ggml_quantize_mat_q8_0_%s", size); snprintf(g, 128, "%s_generic", n);
        quant q = (quant) get(h, n), qg = (quant) get(h, g);
        if (q && qg) {
            std::vector<float> in(4 * K); for (auto & v : in) v = (rand() % 2001 - 1000) / 1000.0f;
            std::vector<unsigned char> x(136 * nb), y(136 * nb); q(in.data(), x.data(), K); qg(in.data(), y.data(), K);
            int worst = 0, count = 0; for (size_t i = 0; i < x.size(); i += 136) for (int j = 0; j < 128; j++) { int d = abs((signed char) x[i + 8 + j] - (signed char) y[i + 8 + j]); if (d > worst) worst = d; if (d) count++; }
            int scales = 0; for (size_t i = 0; i < x.size(); i += 136) if (memcmp(&x[i], &y[i], 8)) scales++;
            printf("  %-28s bytes differ %d, worst %d, blocks with other scales %d of %zu %s\n", n, count, worst, scales, x.size() / 136, scales ? "WRONG" : "");
        }
    }
}
