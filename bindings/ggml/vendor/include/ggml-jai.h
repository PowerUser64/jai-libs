// This binding's own additions to ggml's C API: the CPU variant dispatcher in tools/cpu_dispatch.c.
#pragma once

#include "ggml-backend.h"

#ifdef __cplusplus
extern "C" {
#endif

// The number of CPU backend variants in the archive.
int ggml_jai_cpu_variant_count(void);
// The name of variant `i`, upstream's (haswell, armv8.2_1, apple_m1...), or NULL.
const char * ggml_jai_cpu_variant_name(int i);
// Upstream's score of variant `i` on this machine: 0 if it can't run here.
int ggml_jai_cpu_variant_score(int i);
// Variant `i`'s backend registration, or NULL if it can't run here.
ggml_backend_reg_t ggml_jai_cpu_variant_reg(int i);
// The variant in use.
int ggml_jai_cpu_variant_chosen(void);
// Asks for variant `i` before ggml's registry starts; returns whether it will be used.
int ggml_jai_cpu_variant_prefer(int i);

#ifdef __cplusplus
}
#endif
