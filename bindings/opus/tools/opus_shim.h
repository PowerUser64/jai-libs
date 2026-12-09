/* Fixed-arity forms of opus's variadic `*_ctl` calls: see opus_shim.c. Part of the Jai binding in bindings/opus. */
#ifndef OPUS_SHIM_H
#define OPUS_SHIM_H
#include <opus.h>
#include <opus_multistream.h>

int opus_shim_encoder_set(OpusEncoder *st, int request, opus_int32 value);
int opus_shim_encoder_get(OpusEncoder *st, int request, opus_int32 *value);
int opus_shim_encoder_reset(OpusEncoder *st);

int opus_shim_decoder_set(OpusDecoder *st, int request, opus_int32 value);
int opus_shim_decoder_get(OpusDecoder *st, int request, opus_int32 *value);
int opus_shim_decoder_reset(OpusDecoder *st);

int opus_shim_ms_encoder_set(OpusMSEncoder *st, int request, opus_int32 value);
int opus_shim_ms_encoder_get(OpusMSEncoder *st, int request, opus_int32 *value);
int opus_shim_ms_encoder_reset(OpusMSEncoder *st);
int opus_shim_ms_encoder_state(OpusMSEncoder *st, opus_int32 stream, OpusEncoder **value);

int opus_shim_ms_decoder_set(OpusMSDecoder *st, int request, opus_int32 value);
int opus_shim_ms_decoder_get(OpusMSDecoder *st, int request, opus_int32 *value);
int opus_shim_ms_decoder_reset(OpusMSDecoder *st);
int opus_shim_ms_decoder_state(OpusMSDecoder *st, opus_int32 stream, OpusDecoder **value);
#endif
