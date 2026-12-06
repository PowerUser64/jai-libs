/* A fingerprint of this CPU's approximate reciprocal instruction (RCPPS), which RNNoise's SSE and AVX code uses in its
 * tanh and sigmoid. Intel and AMD, and their generations, implement it with different tables, so RNNoise's output on
 * x64 depends on the CPU as well as on the code path. Shared by tools/rnnoise_jai.c (in the archive) and
 * tools/rcp_signature.c (built by tools/oracle.jai). Written for the Jai binding. SPDX-License-Identifier: MIT */
#ifndef RNNOISE_JAI_RCP_SIGNATURE_H
#define RNNOISE_JAI_RCP_SIGNATURE_H
#if defined(__x86_64__) || defined(_M_X64)
#include <string.h>
#include <xmmintrin.h>
/* FNV-1a over RCPPS of 1 + k / 4096 for k in 0..4095, which covers every table entry. Never 0. */
static unsigned int rnnoise_jai_rcp_signature_impl(void) {
    unsigned int h = 2166136261u;
    int k, j;
    for (k = 0; k < 4096; k += 4) {
        float in[4], out[4];
        for (j = 0; j < 4; j++) in[j] = 1.0f + (float)(k + j) / 4096.0f;
        _mm_storeu_ps(out, _mm_rcp_ps(_mm_loadu_ps(in)));
        for (j = 0; j < 4; j++) {
            unsigned int bits;
            int b;
            memcpy(&bits, &out[j], 4);
            for (b = 0; b < 4; b++) { h ^= (bits >> (8 * b)) & 0xff; h *= 16777619u; }
        }
    }
    return h ? h : 1;
}
#else
static unsigned int rnnoise_jai_rcp_signature_impl(void) { return 0; }
#endif
#endif
