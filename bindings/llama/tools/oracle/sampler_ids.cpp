// Oracle for tests/sampler.jai, maintainers only: what llama.cpp b12359's own samplers pick from fixed logits, with no model
// and nothing else in the way. Build it against a CMake build of llama.cpp b12359, as simple_ids.cpp says, and run it with
// no arguments. The logits, chains and steps here must be the same as in tests/sampler.jai.
#include "llama.h"
#include <cstdio>
#include <vector>

static const int CANDIDATES = 64;
static const int STEPS = 64;

// Distinct at every step, since 37 is coprime with 64, so no sort has a tie to break. Eighths, so exact in a float.
static float logit(int i, int step) {
    return (float) (((i * 37 + step * 11) % CANDIDATES) - 32) / 8.0f;
}

static void run(const char * name, llama_sampler * chain) {
    printf("%s:", name);
    std::vector<llama_token_data> data(CANDIDATES);
    for (int step = 0; step < STEPS; step++) {
        for (int i = 0; i < CANDIDATES; i++) data[i] = llama_token_data{i, logit(i, step), 0.0f};
        llama_token_data_array cur = {data.data(), data.size(), -1, false};
        llama_sampler_apply(chain, &cur);
        llama_token picked = cur.data[cur.selected].id;
        llama_sampler_accept(chain, picked);
        printf(" %d", picked);
    }
    printf("\n");
    llama_sampler_free(chain);
}

static llama_sampler * chain() {
    llama_sampler_chain_params params = llama_sampler_chain_default_params();
    params.no_perf = true;
    return llama_sampler_chain_init(params);
}

int main() {
    llama_sampler * a = chain();
    llama_sampler_chain_add(a, llama_sampler_init_top_k(40));
    llama_sampler_chain_add(a, llama_sampler_init_top_p(0.95f, 1));
    llama_sampler_chain_add(a, llama_sampler_init_temp(0.8f));
    llama_sampler_chain_add(a, llama_sampler_init_dist(42));
    run("USUAL", a);

    llama_sampler * b = chain();
    llama_sampler_chain_add(b, llama_sampler_init_penalties(0, 16, 1.3f, 0.1f, 0.2f));
    llama_sampler_chain_add(b, llama_sampler_init_top_k(20));
    llama_sampler_chain_add(b, llama_sampler_init_top_p(0.9f, 1));
    llama_sampler_chain_add(b, llama_sampler_init_min_p(0.02f, 1));
    llama_sampler_chain_add(b, llama_sampler_init_temp(1.5f));
    llama_sampler_chain_add(b, llama_sampler_init_dist(7));
    run("PENALIZED", b);

    llama_sampler * c = chain();
    llama_sampler_chain_add(c, llama_sampler_init_typical(0.9f, 1));
    llama_sampler_chain_add(c, llama_sampler_init_temp(1.1f));
    llama_sampler_chain_add(c, llama_sampler_init_dist(1234567));
    run("TYPICAL", c);

    // min-p alone before the pick, at a level that removes most candidates: of 64 logits an eighth apart, only those
    // within ln(1/0.3) = 1.20 of the largest stay, 10 of them.
    llama_sampler * e = chain();
    llama_sampler_chain_add(e, llama_sampler_init_min_p(0.3f, 1));
    llama_sampler_chain_add(e, llama_sampler_init_temp(1.0f));
    llama_sampler_chain_add(e, llama_sampler_init_dist(99));
    run("MIN_P", e);

    llama_sampler * d = chain();
    llama_sampler_chain_add(d, llama_sampler_init_greedy());
    run("GREEDY", d);
    return 0;
}
