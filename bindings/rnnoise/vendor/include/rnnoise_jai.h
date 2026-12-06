/* The Jai binding's two additions to RNNoise, in tools/rnnoise_jai.c. SPDX-License-Identifier: MIT */
#ifndef RNNOISE_JAI_H
#define RNNOISE_JAI_H

/* Which code path RNNoise's neural network runs on this CPU: "avx2", "sse4.1" or "sse2" on x64, "neon" on arm64. */
const char *rnnoise_jai_simd(void);

/* A fingerprint of the CPU's approximate reciprocal instruction, whose results differ between x64 CPUs and which
   RNNoise's SSE and AVX code uses; 0 on other CPUs. */
unsigned int rnnoise_jai_rcp_signature(void);

/* Writes the built-in model, as a weights blob, to `out` if it has room for it, and returns the blob's size. */
long long rnnoise_jai_default_model(unsigned char *out, long long capacity);

#endif
