/* Two small additions to RNNoise for the Jai binding, compiled into the archive with RNNoise's own flags.
 * SPDX-License-Identifier: MIT
 *
 * rnnoise_jai_simd        which of RNNoise's code paths this CPU runs: what its run-time dispatch picked on x64.
 * rnnoise_jai_rcp_signature  a fingerprint of the CPU's approximate reciprocal, which RNNoise's x64 code rounds with
 *                            (tools/include/rcp_signature.h); 0 elsewhere
 * rnnoise_jai_default_model  the built-in model as a weights blob, in exactly the format upstream's dump_weights_blob
 *                            writes (src/write_weights.c), so it can be loaded back with rnnoise_model_from_buffer. */
#include <string.h>
#include "nnet.h"
#include "cpu_support.h"
#include "rcp_signature.h"

unsigned int rnnoise_jai_rcp_signature(void) { return rnnoise_jai_rcp_signature_impl(); }

const char *rnnoise_jai_simd(void) {
#if defined(RNN_ENABLE_X86_RTCD)
    /* x86/x86_dnn_map.c's tables: 0 is the C code (built with SSE2 there, which every x64 CPU has), then SSE4.1, AVX2. */
    static const char *const names[] = {"sse2", "sse4.1", "avx2", "avx2"};
    return names[rnn_select_arch() & 3];
#elif defined(__ARM_NEON) || defined(__ARM_NEON__)
    return "neon";
#elif defined(__SSE2__)
    return "sse2";
#else
    return "c";
#endif
}

extern const WeightArray rnnoise_arrays[];

/* Writes the blob to `out` if it has `capacity` bytes, and returns its size either way. */
long long rnnoise_jai_default_model(unsigned char *out, long long capacity) {
    long long total = 0;
    int i;
    for (i = 0; rnnoise_arrays[i].name != NULL; i++) {
        const WeightArray *a = &rnnoise_arrays[i];
        int block_size = (a->size + WEIGHT_BLOCK_SIZE - 1) / WEIGHT_BLOCK_SIZE * WEIGHT_BLOCK_SIZE;
        if (out && total + WEIGHT_BLOCK_SIZE + block_size <= capacity) {
            WeightHead h;
            memset(&h, 0, sizeof(h));
            memcpy(h.head, "DNNw", 4);
            h.version = WEIGHT_BLOB_VERSION;
            h.type = a->type;
            h.size = a->size;
            h.block_size = block_size;
            strncpy(h.name, a->name, sizeof(h.name) - 1);
            memcpy(out + total, &h, WEIGHT_BLOCK_SIZE);
            memcpy(out + total + WEIGHT_BLOCK_SIZE, a->data, a->size);
            memset(out + total + WEIGHT_BLOCK_SIZE + a->size, 0, block_size - a->size);
        }
        total += WEIGHT_BLOCK_SIZE + block_size;
    }
    return total;
}
