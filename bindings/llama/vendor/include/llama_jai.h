// This binding's additions to llama.cpp's C API (tools/llama_jai.cpp): pointers where llama.h passes structs, and a
// call that fills a batch.
#pragma once

#include "llama.h"

#ifdef __cplusplus
extern "C" {
#endif

void llama_jai_model_default_params(struct llama_model_params * out);
void llama_jai_context_default_params(struct llama_context_params * out);
struct llama_model * llama_jai_model_load_from_file(const char * path, const struct llama_model_params * params);
struct llama_context * llama_jai_init_from_model(struct llama_model * model, const struct llama_context_params * params);
struct llama_sampler * llama_jai_sampler_chain_init(bool no_perf);
// Decodes `n_tokens` tokens as one sequence `seq_id`, at positions from `pos0`, with logits for the last token only or
// for every one. Returns what llama_decode returns, or -1 for no tokens.
int32_t llama_jai_decode(struct llama_context * ctx, const llama_token * tokens, int32_t n_tokens, llama_pos pos0, llama_seq_id seq_id, bool all_logits);

#ifdef __cplusplus
}
#endif
