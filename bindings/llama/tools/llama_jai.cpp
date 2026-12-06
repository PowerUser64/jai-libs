// llama.cpp's calls that pass or return big structs by value, given pointers instead, so that no binding has to rely
// on each platform's rules for passing structs; and one call that fills a batch, which llama.h leaves to the caller.
// Built into the archive by tools/build_libs.jai.
#include "llama_jai.h"

extern "C" {

void llama_jai_model_default_params(struct llama_model_params * out) {
    *out = llama_model_default_params();
}

void llama_jai_context_default_params(struct llama_context_params * out) {
    *out = llama_context_default_params();
}

struct llama_model * llama_jai_model_load_from_file(const char * path, const struct llama_model_params * params) {
    return llama_model_load_from_file(path, *params);
}

struct llama_context * llama_jai_init_from_model(struct llama_model * model, const struct llama_context_params * params) {
    return llama_init_from_model(model, *params);
}

struct llama_sampler * llama_jai_sampler_chain_init(bool no_perf) {
    struct llama_sampler_chain_params params = llama_sampler_chain_default_params();
    params.no_perf = no_perf;
    return llama_sampler_chain_init(params);
}

int32_t llama_jai_decode(struct llama_context * ctx, const llama_token * tokens, int32_t n_tokens, llama_pos pos0, llama_seq_id seq_id, bool all_logits) {
    if (n_tokens <= 0) return -1;
    struct llama_batch batch = llama_batch_init(n_tokens, 0, 1);
    for (int32_t i = 0; i < n_tokens; i++) {
        batch.token[i] = tokens[i];
        batch.pos[i] = pos0 + i;
        batch.n_seq_id[i] = 1;
        batch.seq_id[i][0] = seq_id;
        batch.logits[i] = all_logits || i == n_tokens - 1;
    }
    batch.n_tokens = n_tokens;
    int32_t result = llama_decode(ctx, batch);
    llama_batch_free(batch);
    return result;
}

}
