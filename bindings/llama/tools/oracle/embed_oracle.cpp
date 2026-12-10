// Oracle for tests/golden.jai, maintainers only: the mean-pooled, L2-normalized embedding of a text through
// llama.cpp b12359's libllama, as examples/embedding would make it (that example asserts on this model at b12359).
// Build it as simple_ids.cpp says, and run: embed_oracle stories15M-q4_0.gguf "The cat sat on the mat."
#include "llama.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
int main(int argc, char ** argv) {
    ggml_backend_load_all();
    llama_model_params mp = llama_model_default_params();
    llama_model * model = llama_model_load_from_file(argv[1], mp);
    const llama_vocab * vocab = llama_model_get_vocab(model);
    std::string text = argv[2];
    int n = -llama_tokenize(vocab, text.c_str(), text.size(), NULL, 0, true, false);
    std::vector<llama_token> toks(n);
    llama_tokenize(vocab, text.c_str(), text.size(), toks.data(), n, true, false);
    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = 512; cp.n_batch = 512; cp.n_ubatch = 512; cp.embeddings = true; cp.pooling_type = LLAMA_POOLING_TYPE_MEAN;
    cp.n_threads = 4; cp.n_threads_batch = 4;
    llama_context * ctx = llama_init_from_model(model, cp);
    llama_batch batch = llama_batch_init(n, 0, 1);
    for (int i = 0; i < n; i++) { batch.token[i] = toks[i]; batch.pos[i] = i; batch.n_seq_id[i] = 1; batch.seq_id[i][0] = 0; batch.logits[i] = true; }
    batch.n_tokens = n;
    if (llama_decode(ctx, batch)) { fprintf(stderr, "decode failed\n"); return 1; }
    const float * e = llama_get_embeddings_seq(ctx, 0);
    int d = llama_model_n_embd_out(model);
    double sum = 0; for (int i = 0; i < d; i++) sum += (double) e[i] * e[i];
    double norm = std::sqrt(sum);
    for (int i = 0; i < d; i++) printf("%.9g\n", e[i] / norm);
    fprintf(stderr, "tokens %d dim %d\n", n, d);
    return 0;
}
