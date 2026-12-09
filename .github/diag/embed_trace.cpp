// Temporary diagnostics: the golden embedding through upstream's libllama, writing every graph node's values to a file.
// Records: name\0 type(i32) nbytes(i64) bytes, in execution order. embed_trace model text out.trace
#include "llama.h"
#include "ggml.h"
#include "ggml-backend.h"
#include <cstdio>
#include <cstdint>
#include <string>
#include <vector>
static FILE * out;
static bool trace(struct ggml_tensor * t, bool ask, void *) {
    if (ask) return true;
    size_t n = ggml_nbytes(t);
    std::vector<char> data(n);
    ggml_backend_tensor_get(t, data.data(), 0, n);
    char name[128] = {0};
    snprintf(name, sizeof(name), "%s|%s|%lldx%lldx%lld", t->name, ggml_op_name(t->op), (long long) t->ne[0], (long long) t->ne[1], (long long) t->ne[2]);
    int32_t type = t->type;
    int64_t bytes = n;
    fwrite(name, 1, 128, out); fwrite(&type, 4, 1, out); fwrite(&bytes, 8, 1, out); fwrite(data.data(), 1, n, out);
    return true;
}
int main(int, char ** argv) {
    ggml_backend_load_all();
    llama_model_params mp = llama_model_default_params();
    llama_model * model = llama_model_load_from_file(argv[1], mp);
    const llama_vocab * vocab = llama_model_get_vocab(model);
    std::string text = argv[2];
    int n = -llama_tokenize(vocab, text.c_str(), text.size(), NULL, 0, true, false);
    std::vector<llama_token> toks(n);
    llama_tokenize(vocab, text.c_str(), text.size(), toks.data(), n, true, false);
    out = fopen(argv[3], "wb");
    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = 512; cp.n_batch = 512; cp.n_ubatch = 512; cp.embeddings = true; cp.pooling_type = LLAMA_POOLING_TYPE_MEAN;
    cp.n_threads = 4; cp.n_threads_batch = 4;
    cp.cb_eval = trace;
    llama_context * ctx = llama_init_from_model(model, cp);
    llama_batch batch = llama_batch_init(n, 0, 1);
    for (int i = 0; i < n; i++) { batch.token[i] = toks[i]; batch.pos[i] = i; batch.n_seq_id[i] = 1; batch.seq_id[i][0] = 0; batch.logits[i] = true; }
    batch.n_tokens = n;
    if (llama_decode(ctx, batch)) { fprintf(stderr, "decode failed\n"); return 1; }
    fclose(out);
    fprintf(stderr, "tokens %d\n", n);
    return 0;
}
