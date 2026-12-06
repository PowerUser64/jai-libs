// whisper.cpp's calls that pass or return big structs by value, given pointers instead, so that no binding has to
// rely on each platform's rules for passing structs. Built into the archive by tools/build_libs.jai.
#include "whisper_jai.h"

extern "C" {

struct whisper_context * whisper_jai_init_from_file_no_state(const char * path, const struct whisper_context_params * params) {
    return whisper_init_from_file_with_params_no_state(path, *params);
}

struct whisper_context * whisper_jai_init_from_buffer_no_state(void * buffer, size_t size, const struct whisper_context_params * params) {
    return whisper_init_from_buffer_with_params_no_state(buffer, size, *params);
}

int whisper_jai_full_with_state(struct whisper_context * ctx, struct whisper_state * state, const struct whisper_full_params * params, const float * samples, int n_samples) {
    return whisper_full_with_state(ctx, state, *params, samples, n_samples);
}

void whisper_jai_token_data(struct whisper_state * state, int i_segment, int i_token, whisper_token_data * out) {
    *out = whisper_full_get_token_data_from_state(state, i_segment, i_token);
}

}
