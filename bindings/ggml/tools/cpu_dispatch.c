// Chooses ggml's CPU backend at run time, from the variants linked into the archive (see tools/build_libs.jai).
//
// Upstream builds each variant as a shared library and ggml_backend_load_best() loads the one whose score is highest;
// here every variant is in the archive, each with its own names, and this file stands in for that loader. It defines
// ggml_backend_cpu_reg(), which ggml's registry calls when it starts. The scoring is upstream's own (cpu-feats.cpp,
// compiled without the variant's instruction-set flags), so the choice is the same as upstream's.
#include <string.h>

#include "ggml-backend.h"

#define GGML_JAI_CPU_VARIANT(id, name) ggml_backend_reg_t ggml_jai_cpu_reg_##id(void); int ggml_jai_cpu_score_##id(void);
#include "cpu_variants.h"
#undef GGML_JAI_CPU_VARIANT

struct ggml_jai_cpu_variant {
    const char * name;
    ggml_backend_reg_t (*reg)(void);
    int (*score)(void);
};

static const struct ggml_jai_cpu_variant variants[] = {
#define GGML_JAI_CPU_VARIANT(id, name) { name, ggml_jai_cpu_reg_##id, ggml_jai_cpu_score_##id },
#include "cpu_variants.h"
#undef GGML_JAI_CPU_VARIANT
};

#define VARIANT_COUNT ((int) (sizeof(variants) / sizeof(variants[0])))

// -1 until chosen. Choosing twice at once gives the same answer, so a race does no harm.
static int chosen = -1;
static int preferred = -1;

static int choose(void) {
    if (chosen >= 0) return chosen;
    int best = 0;
    int best_score = 0;
    for (int i = 0; i < VARIANT_COUNT; i++) {
        int score = variants[i].score();
        if (score > best_score) {
            best = i;
            best_score = score;
        }
    }
    if (preferred >= 0 && variants[preferred].score() > 0) best = preferred;
    chosen = best;
    return chosen;
}

// What ggml's registry calls: the CPU backend for this machine.
ggml_backend_reg_t ggml_backend_cpu_reg(void) {
    return variants[choose()].reg();
}

// The number of variants in the archive.
int ggml_jai_cpu_variant_count(void) {
    return VARIANT_COUNT;
}

// The name of variant `i`, upstream's (haswell, armv8.2_1, apple_m1...), or NULL.
const char * ggml_jai_cpu_variant_name(int i) {
    return i >= 0 && i < VARIANT_COUNT ? variants[i].name : NULL;
}

// Upstream's score of variant `i` on this machine: 0 if it can't run here, higher for a better fit.
int ggml_jai_cpu_variant_score(int i) {
    return i >= 0 && i < VARIANT_COUNT ? variants[i].score() : 0;
}

// Variant `i`'s backend registration, whether chosen or not, or NULL if it can't run here. Its devices work like the
// chosen one's, but aren't in ggml's device list.
ggml_backend_reg_t ggml_jai_cpu_variant_reg(int i) {
    if (i < 0 || i >= VARIANT_COUNT || variants[i].score() <= 0) return NULL;
    return variants[i].reg();
}

// The variant in use, chosen when ggml's registry starts.
int ggml_jai_cpu_variant_chosen(void) {
    return choose();
}

// Asks for variant `i` instead of the best one. Works only before ggml's registry starts, and only for a variant
// that can run here; returns whether the request will be honored.
int ggml_jai_cpu_variant_prefer(int i) {
    if (chosen >= 0 || i < 0 || i >= VARIANT_COUNT || variants[i].score() <= 0) return chosen == i;
    preferred = i;
    return 1;
}
