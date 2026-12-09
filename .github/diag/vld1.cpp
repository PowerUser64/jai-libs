// Temporary diagnostics: the smallest check of vld1_s8_x4. Prints each of the four vectors' first bytes.
#include <arm_neon.h>
#include <cstdio>
int main() {
    int8_t in[32]; for (int i = 0; i < 32; i++) in[i] = i + 1;
    volatile const int8_t * p = in;
    int8x8x4_t v = vld1_s8_x4((const int8_t *) p);
    int bad = 0;
    for (int r = 0; r < 4; r++) {
        int8_t out[8]; vst1_s8(out, v.val[r]);
        printf(" val[%d]=", r); for (int i = 0; i < 8; i++) { printf("%d,", out[i]); if (out[i] != r * 8 + i + 1) bad = 1; }
    }
    printf(" %s\n", bad ? "WRONG" : "right");
}
