/* BLAKE3's portable C in one file, for BuildCpp. The SIMD versions are left out: they need assembly files or per-file
   compiler flags, and give the same digests. The published archive has them. */
#define NDEBUG
#define BLAKE3_NO_SSE2
#define BLAKE3_NO_SSE41
#define BLAKE3_NO_AVX2
#define BLAKE3_NO_AVX512
#include "blake3.c"
#include "blake3_dispatch.c"
#include "blake3_portable.c"
