/* Fixed-arity forms of opus's variadic `*_ctl` calls, which Jai can't call portably: on arm64 macOS, for one, variadic
   arguments go on the stack. Each takes the request number and either a value or a place for one, which is all any
   request in opus.h needs, apart from the multistream requests that hand out a sub-state (opus_shim_*_state).
   Part of the Jai binding in bindings/opus; MIT, as is the rest of this repository's own code. */
#include "opus_shim.h"

int opus_shim_encoder_set(OpusEncoder *st, int request, opus_int32 value) { return opus_encoder_ctl(st, request, value); }
int opus_shim_encoder_get(OpusEncoder *st, int request, opus_int32 *value) { return opus_encoder_ctl(st, request, value); }
int opus_shim_encoder_reset(OpusEncoder *st) { return opus_encoder_ctl(st, OPUS_RESET_STATE); }

int opus_shim_decoder_set(OpusDecoder *st, int request, opus_int32 value) { return opus_decoder_ctl(st, request, value); }
int opus_shim_decoder_get(OpusDecoder *st, int request, opus_int32 *value) { return opus_decoder_ctl(st, request, value); }
int opus_shim_decoder_reset(OpusDecoder *st) { return opus_decoder_ctl(st, OPUS_RESET_STATE); }

int opus_shim_ms_encoder_set(OpusMSEncoder *st, int request, opus_int32 value) { return opus_multistream_encoder_ctl(st, request, value); }
int opus_shim_ms_encoder_get(OpusMSEncoder *st, int request, opus_int32 *value) { return opus_multistream_encoder_ctl(st, request, value); }
int opus_shim_ms_encoder_reset(OpusMSEncoder *st) { return opus_multistream_encoder_ctl(st, OPUS_RESET_STATE); }
int opus_shim_ms_encoder_state(OpusMSEncoder *st, opus_int32 stream, OpusEncoder **value) {
    return opus_multistream_encoder_ctl(st, OPUS_MULTISTREAM_GET_ENCODER_STATE_REQUEST, stream, value);
}

int opus_shim_ms_decoder_set(OpusMSDecoder *st, int request, opus_int32 value) { return opus_multistream_decoder_ctl(st, request, value); }
int opus_shim_ms_decoder_get(OpusMSDecoder *st, int request, opus_int32 *value) { return opus_multistream_decoder_ctl(st, request, value); }
int opus_shim_ms_decoder_reset(OpusMSDecoder *st) { return opus_multistream_decoder_ctl(st, OPUS_RESET_STATE); }
int opus_shim_ms_decoder_state(OpusMSDecoder *st, opus_int32 stream, OpusDecoder **value) {
    return opus_multistream_decoder_ctl(st, OPUS_MULTISTREAM_GET_DECODER_STATE_REQUEST, stream, value);
}
