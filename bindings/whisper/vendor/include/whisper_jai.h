// This binding's additions to whisper.cpp's C API (tools/whisper_jai.cpp): pointers where whisper.h passes structs.
#pragma once

#include "whisper.h"

#ifdef __cplusplus
extern "C" {
#endif

struct whisper_context * whisper_jai_init_from_file_no_state(const char * path, const struct whisper_context_params * params);
struct whisper_context * whisper_jai_init_from_buffer_no_state(void * buffer, size_t size, const struct whisper_context_params * params);
int whisper_jai_full_with_state(struct whisper_context * ctx, struct whisper_state * state, const struct whisper_full_params * params, const float * samples, int n_samples);
void whisper_jai_token_data(struct whisper_state * state, int i_segment, int i_token, whisper_token_data * out);

#ifdef __cplusplus
}
#endif
