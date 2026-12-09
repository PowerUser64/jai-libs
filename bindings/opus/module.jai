// Opus: the audio codec of WebRTC, Discord and most of the web, for speech and music alike, at 6 to 510 kbit/s and 2.5
// to 120 ms of delay. This module encodes and decodes Opus packets, reads and writes `.opus` files (Ogg Opus), and
// handles surround sound, packet loss and repacketizing.
//
// ```jai
// #import "Math";
// encoder, error := open_opus_encoder(48000, channels = 1);
// defer close(*encoder);
// assert(!error.kind);
// decoder := open_opus_decoder(48000, channels = 1);
// defer close(*decoder);
//
// tone: [960] float32;   // 20 ms at 48 kHz
// for * tone it.* = 0.5 * sin(TAU * 440 * it_index / 48000.0);
// packet := encode(*encoder, tone);
// defer array_free(packet);
// assert(packet.count > 2);
//
// out: [960] float32;
// samples := decode(*decoder, packet, out);
// assert(samples == 960);
// ```
//
// Memory: libopus and opusfile allocate their own state with `malloc`, not `context.allocator`, and [close] frees it;
// what this module hands you, such as a packet from [encode] or the samples of [read_ogg_opus], comes from
// `context.allocator`, so `,, temp` works on any call.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "opus/c";`, which is the module this one
// uses, so `encoder.handle` passes straight to it. Its `*_ctl` requests go through the fixed-arity `opus_shim_*`
// functions there, as Jai can't call C's variadic ones portably.

#import "Basic";
#import "Math";
#import "File";
#import "File_Utilities";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

#load "ogg.jai";

// ---- Basics --------------------------------------------------------------------------------------------------

// The version of libopus linked in, such as "libopus 1.6.1". Static.
opus_version :: () -> string {
    return to_string(C.opus_get_version_string());
} @UseResult

// The sample rates the codec runs at. Opus always codes at 48 kHz inside, and converts at the edges.
OPUS_SAMPLE_RATES :: int.[8000, 12000, 16000, 24000, 48000];

// What the encoder is for. It sets the trade-offs and can't change the decoder's job, which handles any packet.
Opus_Application :: enum s32 {
    VOIP                :: 2048; // Speech: favours intelligibility, adds noise suppression-friendly processing.
    AUDIO               :: 2049; // Music and mixed content: closest to the input. The default.
    RESTRICTED_LOWDELAY :: 2051; // Lowest delay (2.5 ms lookahead less): CELT only, so no speech-optimized modes.
    RESTRICTED_SILK     :: 2052; // Experts only: SILK only, and no CELT state at all.
    RESTRICTED_CELT     :: 2053; // Experts only: CELT only, and no SILK state at all.
}

// A hint about the input, which tunes the choice between SILK and CELT.
Opus_Signal :: enum s32 {
    AUTO  :: -1000;
    VOICE :: 3001;
    MUSIC :: 3002;
}

// The audio bandwidth: the highest frequency a packet carries, which the encoder picks or you cap.
Opus_Bandwidth :: enum s32 {
    AUTO          :: -1000;
    NARROWBAND    :: 1101; // 4 kHz
    MEDIUMBAND    :: 1102; // 6 kHz
    WIDEBAND      :: 1103; // 8 kHz
    SUPERWIDEBAND :: 1104; // 12 kHz
    FULLBAND      :: 1105; // 20 kHz
}

// Which of Opus's two codecs coded a packet: SILK (linear prediction, for speech), CELT (MDCT, for music and low delay),
// or both at once (HYBRID: SILK below 8 kHz, CELT above).
Opus_Mode :: enum u8 {
    SILK;
    HYBRID;
    CELT;
}

// `bitrate` values with special meanings, for [Opus_Encoder_Options] and [set_bitrate].
OPUS_BITRATE_AUTO :: -1000; // Chosen from the sample rate and channel count. The default.
OPUS_BITRATE_MAX  :: -1;    // As high as the packet size allows.

// ---- Errors --------------------------------------------------------------------------------------------------

// What went wrong, for callers that branch on it.
Opus_Error_Kind :: enum u8 {
    NONE;
    BAD_ARG;          // An argument out of range: a sample rate, frame size or setting opus doesn't take.
    BUFFER_TOO_SMALL; // The output slice can't hold the result.
    INTERNAL;         // opus or opusfile failed inside.
    INVALID_PACKET;   // A packet is corrupt or truncated. Decoding can go on: treat it as lost, with [conceal].
    UNIMPLEMENTED;    // Not supported by this build, such as DRED.
    INVALID_STATE;    // The handle is in a state where this isn't allowed.
    ALLOC_FAIL;       // Out of memory.
    NOT_OPEN;         // A zero or closed handle.
    IO;               // A file couldn't be opened, read or written.
    NOT_OPUS;         // The data isn't Ogg Opus.
    BAD_FILE;         // Ogg Opus, but damaged: a bad header, link or timestamp.
    HOLE;             // Data was missing in the middle of a file. Reading can go on.
    NOT_SEEKABLE;     // The source can't seek.
}

// An error: what kind, the library's own number, and a message in temporary storage. `kind` is `.NONE` on success, so
// `if error.kind` reads naturally. Errors never need freeing.
Opus_Error :: struct {
    kind: Opus_Error_Kind;
    code: s32;       // libopus's OPUS_* or opusfile's OP_* number, or 0 for a check of this module's own.
    message: string; // Temporary.
}

// One line, in temporary storage: "no error", or "BAD_ARG: opus.encode: ...".
error_text :: (error: Opus_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// ---- Encoding ------------------------------------------------------------------------------------------------

// Settings for [open_opus_encoder], [open_surround_encoder] and [open_multistream_encoder], with opus's defaults. Each
// also has a setter, such as [set_bitrate], for changing it while encoding.
Opus_Encoder_Options :: struct {
    bitrate := OPUS_BITRATE_AUTO;   // Bits per second, 500 to 512000 per channel, or OPUS_BITRATE_AUTO or OPUS_BITRATE_MAX.
    complexity := 10;               // 0 (fastest) to 10 (best).
    vbr := true;                    // Variable bitrate. Off gives every packet the same size: constant bitrate.
    constrained_vbr := true;        // With `vbr`, keep the rate within one packet's worth of the target, as for streaming.
    inband_fec := false;            // Add forward error correction data, so [decode_fec] can rebuild a lost packet. SILK and hybrid modes only.
    packet_loss_percent := 0;       // Expected loss, 0 to 100. Raises FEC and robustness, at a cost in quality.
    dtx := false;                   // Discontinuous transmission: nearly empty packets during silence.
    signal := Opus_Signal.AUTO;
    max_bandwidth := Opus_Bandwidth.FULLBAND;
    bandwidth := Opus_Bandwidth.AUTO; // Forces one bandwidth, unlike `max_bandwidth`.
    force_channels := 0;            // 0 lets the encoder choose; 1 forces mono coding of stereo input; 2 stereo.
    lsb_depth := 24;                // Bits of real resolution in the input, 8 to 24: lets the encoder ignore noise below it.
    prediction_disabled := false;   // Makes each packet decodable alone, at a cost in quality.
    phase_inversion_disabled := false; // Avoids stereo phase inversion, for output that is later downmixed to mono.
}

// An Opus encoder for one stream of one or two channels. Make one with [open_opus_encoder]; release it with [close].
// Feed it frames of 2.5, 5, 10, 20, 40, 60, 80, 100 or 120 ms with [encode]. Don't share one between threads; separate
// ones may run on separate threads.
Opus_Encoder :: struct {
    handle: *C.OpusEncoder;
    sample_rate: int;  // 8000, 12000, 16000, 24000 or 48000.
    channels: int;     // 1 or 2.
    application: Opus_Application;
}

// Makes an encoder. Pair it with [close], which is safe even when this fails. Fails with `.BAD_ARG` for a sample rate
// not in OPUS_SAMPLE_RATES, a channel count other than 1 or 2, or a setting out of range.
open_opus_encoder :: (sample_rate := 48000, channels := 2, application := Opus_Application.AUDIO, options := Opus_Encoder_Options.{}) -> Opus_Encoder, Opus_Error {
    error := check_rate_and_channels("open_opus_encoder", sample_rate, channels, 2);
    if error.kind return .{}, error;
    code: s32;
    handle := C.opus_encoder_create(xx sample_rate, xx channels, xx application, *code);
    if !handle return .{}, opus_error(code, "opus.open_opus_encoder");
    e := Opus_Encoder.{handle = handle, sample_rate = sample_rate, channels = channels, application = application};
    error = configure(*e, options);
    if error.kind { close(*e); return .{}, error; }
    return e, .{};
} @Opens

// Frees an encoder, and zeroes it. Safe twice, and on a zero or failed value.
close :: (e: *Opus_Encoder) {
    if e.handle C.opus_encoder_destroy(e.handle);
    e.* = .{};
}

// Encodes one frame of interleaved samples, `channels` values per moment, into `out`, and returns the packet's size in
// bytes. Floats are nominally -1 to 1. The frame is `pcm.count / channels` samples per channel, and must last 2.5, 5,
// 10, 20, 40, 60, 80, 100 or 120 ms: 960 samples is 20 ms at 48 kHz. 4000 bytes always holds a packet, and `out`'s size
// also caps the bitrate. A 1- or 2-byte result means the encoder had nothing to send, under [set_dtx].
encode :: (e: *Opus_Encoder, pcm: [] float32, out: [] u8) -> bytes: int, Opus_Error {
    frame, error := check_frame(e, "encode", pcm.count, out.count);
    if error.kind return 0, error;
    n := C.opus_encode_float(e.handle, pcm.data, xx frame, out.data, xx min(out.count, S32_MAX));
    if n < 0 return 0, opus_error(n, "opus.encode");
    return n, .{};
}

// The same, from 16-bit samples.
encode :: (e: *Opus_Encoder, pcm: [] s16, out: [] u8) -> bytes: int, Opus_Error {
    frame, error := check_frame(e, "encode", pcm.count, out.count);
    if error.kind return 0, error;
    n := C.opus_encode(e.handle, pcm.data, xx frame, out.data, xx min(out.count, S32_MAX));
    if n < 0 return 0, opus_error(n, "opus.encode");
    return n, .{};
}

// Encodes one frame, as above, into a packet from `context.allocator`, which you free. Empty on failure.
encode :: (e: *Opus_Encoder, pcm: [] $T) -> packet: [] u8, Opus_Error
#modify { return T == float32 || T == s16, "opus.encode: takes [] float32 or [] s16 samples"; } {
    buffer: [MAX_PACKET] u8 = ---;
    n, error := encode(e, pcm, buffer);
    if error.kind return .{}, error;
    return array_copy(array_view(buffer, 0, n)), .{};
}

// The most bytes one packet of one stream can take: 120 ms of 20 ms frames at the highest rate, with framing.
MAX_PACKET :: 1275 * 6 + 7;

// Sets every option at once, as [open_opus_encoder] does. Stops at the first one opus refuses.
configure :: (e: *Opus_Encoder, options: Opus_Encoder_Options) -> Opus_Error {
    return configure_any(e, options);
}

// Sets the target bitrate in bits per second, or OPUS_BITRATE_AUTO or OPUS_BITRATE_MAX. Takes effect from the next frame.
set_bitrate :: (e: *Opus_Encoder, bits_per_second: int) -> Opus_Error { return set(e, C.OPUS_SET_BITRATE_REQUEST, bits_per_second, "set_bitrate"); }
// Sets how hard the encoder works, 0 (fastest) to 10 (best, the default).
set_complexity :: (e: *Opus_Encoder, complexity: int) -> Opus_Error { return set(e, C.OPUS_SET_COMPLEXITY_REQUEST, complexity, "set_complexity"); }
// Turns variable bitrate on (the default) or off. Off is constant bitrate: every packet the same size.
set_vbr :: (e: *Opus_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_VBR_REQUEST, xx on, "set_vbr"); }
// Turns constrained VBR on (the default) or off: the rate stays within one packet's worth of the target.
set_constrained_vbr :: (e: *Opus_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_VBR_CONSTRAINT_REQUEST, xx on, "set_constrained_vbr"); }
// Turns in-band forward error correction on or off: each packet then carries a coarse copy of the one before, which
// [decode_fec] uses when that one is lost. It only applies in SILK and hybrid modes, so it favours speech settings.
set_inband_fec :: (e: *Opus_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_INBAND_FEC_REQUEST, xx on, "set_inband_fec"); }
// Tells the encoder how much loss to expect, 0 to 100 percent. With FEC on, more loss means more FEC data.
set_packet_loss_percent :: (e: *Opus_Encoder, percent: int) -> Opus_Error { return set(e, C.OPUS_SET_PACKET_LOSS_PERC_REQUEST, percent, "set_packet_loss_percent"); }
// Turns discontinuous transmission on or off: during silence, packets shrink to a byte or two, and [in_dtx] says so.
set_dtx :: (e: *Opus_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_DTX_REQUEST, xx on, "set_dtx"); }
// Tells the encoder what the input is.
set_signal :: (e: *Opus_Encoder, signal: Opus_Signal) -> Opus_Error { return set(e, C.OPUS_SET_SIGNAL_REQUEST, xx signal, "set_signal"); }
// Caps the bandwidth the encoder may choose.
set_max_bandwidth :: (e: *Opus_Encoder, bandwidth: Opus_Bandwidth) -> Opus_Error { return set(e, C.OPUS_SET_MAX_BANDWIDTH_REQUEST, xx bandwidth, "set_max_bandwidth"); }
// Forces one bandwidth, or `.AUTO` to let the encoder choose.
set_bandwidth :: (e: *Opus_Encoder, bandwidth: Opus_Bandwidth) -> Opus_Error { return set(e, C.OPUS_SET_BANDWIDTH_REQUEST, xx bandwidth, "set_bandwidth"); }
// Forces mono (1) or stereo (2) coding, or 0 to let the encoder choose.
set_force_channels :: (e: *Opus_Encoder, channels: int) -> Opus_Error { return set(e, C.OPUS_SET_FORCE_CHANNELS_REQUEST, ifx channels == 0 then OPUS_AUTO else channels, "set_force_channels"); }
// Says how many bits of the input are real, 8 to 24.
set_lsb_depth :: (e: *Opus_Encoder, bits: int) -> Opus_Error { return set(e, C.OPUS_SET_LSB_DEPTH_REQUEST, bits, "set_lsb_depth"); }
// Turns inter-frame prediction off, so that every packet decodes on its own, or back on.
set_prediction_disabled :: (e: *Opus_Encoder, disabled: bool) -> Opus_Error { return set(e, C.OPUS_SET_PREDICTION_DISABLED_REQUEST, xx disabled, "set_prediction_disabled"); }
// Turns stereo phase inversion off, for output that will be downmixed to mono, or back on.
set_phase_inversion_disabled :: (e: *Opus_Encoder, disabled: bool) -> Opus_Error { return set(e, C.OPUS_SET_PHASE_INVERSION_DISABLED_REQUEST, xx disabled, "set_phase_inversion_disabled"); }
// Changes the application, which only `.VOIP` and `.AUDIO` may do, and only before the first frame.
set_application :: (e: *Opus_Encoder, application: Opus_Application) -> Opus_Error {
    error := set(e, C.OPUS_SET_APPLICATION_REQUEST, xx application, "set_application");
    if !error.kind e.application = application;
    return error;
}

// The bitrate in use, in bits per second: the target, or what OPUS_BITRATE_AUTO chose. Asserts on a zero value, as do
// the other getters below.
bitrate :: (e: Opus_Encoder) -> int { return get(e, C.OPUS_GET_BITRATE_REQUEST, "bitrate"); } @UseResult

// How many samples per channel, at the encoder's rate, the output lags the input: the encoder's lookahead. A decoder's
// output is this much later than what was encoded, so skip this many from the start, as Ogg Opus's pre-skip does.
lookahead :: (e: Opus_Encoder) -> samples: int { return get(e, C.OPUS_GET_LOOKAHEAD_REQUEST, "lookahead"); } @UseResult

// The final state of the range coder after the last packet: a decoder of the same packet reaches the same value, which
// checks that both saw the same bits. Upstream's test vectors use it.
final_range :: (e: Opus_Encoder) -> u32 { return cast,no_check(u32) get(e, C.OPUS_GET_FINAL_RANGE_REQUEST, "final_range"); } @UseResult

// True if the last packet was sent as silence under [set_dtx].
in_dtx :: (e: Opus_Encoder) -> bool { return get(e, C.OPUS_GET_IN_DTX_REQUEST, "in_dtx") != 0; } @UseResult

// Forgets everything heard so far, as if newly opened, keeping the settings. Use it between unrelated streams.
reset :: (e: *Opus_Encoder) -> Opus_Error {
    if !e.handle return not_open("reset", "Opus_Encoder", "open_opus_encoder");
    return opus_error(C.opus_shim_encoder_reset(e.handle), "opus.reset");
}

// ---- Decoding ------------------------------------------------------------------------------------------------

// An Opus decoder for one stream, giving one or two channels at any of OPUS_SAMPLE_RATES, whatever the encoder used.
// Make one with [open_opus_decoder]; release it with [close]. Don't share one between threads.
Opus_Decoder :: struct {
    handle: *C.OpusDecoder;
    sample_rate: int;
    channels: int;
}

// Makes a decoder. Pair it with [close], which is safe even when this fails. A stereo stream decodes to mono and back
// as asked. Fails with `.BAD_ARG` for a sample rate not in OPUS_SAMPLE_RATES or a channel count other than 1 or 2.
open_opus_decoder :: (sample_rate := 48000, channels := 2) -> Opus_Decoder, Opus_Error {
    error := check_rate_and_channels("open_opus_decoder", sample_rate, channels, 2);
    if error.kind return .{}, error;
    code: s32;
    handle := C.opus_decoder_create(xx sample_rate, xx channels, *code);
    if !handle return .{}, opus_error(code, "opus.open_opus_decoder");
    return .{handle = handle, sample_rate = sample_rate, channels = channels}, .{};
} @Opens

// Frees a decoder, and zeroes it. Safe twice, and on a zero or failed value.
close :: (d: *Opus_Decoder) {
    if d.handle C.opus_decoder_destroy(d.handle);
    d.* = .{};
}

// Decodes one packet into `out`, interleaved, and returns how many samples per channel it held. `out` must hold the
// whole packet: 120 ms (5760 samples per channel at 48 kHz) always does. An empty packet means a lost one, as for
// [conceal]. Fails with `.INVALID_PACKET` for a corrupt packet; the decoder is still fine, so conceal it and go on.
decode :: (d: *Opus_Decoder, packet: [] u8, out: [] float32) -> samples: int, Opus_Error {
    if !d.handle return 0, not_open("decode", "Opus_Decoder", "open_opus_decoder");
    n := C.opus_decode_float(d.handle, ifx packet.count then packet.data else null, xx packet.count, out.data, xx (out.count / d.channels), 0);
    if n < 0 return 0, opus_error(n, "opus.decode");
    return n, .{};
}

// The same, to 16-bit samples.
decode :: (d: *Opus_Decoder, packet: [] u8, out: [] s16) -> samples: int, Opus_Error {
    if !d.handle return 0, not_open("decode", "Opus_Decoder", "open_opus_decoder");
    n := C.opus_decode(d.handle, ifx packet.count then packet.data else null, xx packet.count, out.data, xx (out.count / d.channels), 0);
    if n < 0 return 0, opus_error(n, "opus.decode");
    return n, .{};
}

// Decodes one packet into samples from `context.allocator`, which you free: exactly as many as the packet holds.
decode :: (d: *Opus_Decoder, packet: [] u8) -> [] float32, Opus_Error {
    if !d.handle return .{}, not_open("decode", "Opus_Decoder", "open_opus_decoder");
    if !packet.count return .{}, bad_arg("opus.decode: an empty packet; use conceal() to fill in a lost one");
    samples := C.opus_decoder_get_nb_samples(d.handle, packet.data, xx packet.count);
    if samples < 0 return .{}, opus_error(samples, "opus.decode");
    out := NewArray(samples * d.channels, float32, initialized = false);
    n, error := decode(d, packet, out);
    if error.kind { array_free(out); return .{}, error; }
    out.count = n * d.channels;
    return out, .{};
}

// Fills in for a lost packet: packet loss concealment. `out` decides how much, and must be a multiple of 2.5 ms: pass
// the lost packet's length, which [last_packet_duration] gives if packets are all alike. Returns samples per channel.
conceal :: (d: *Opus_Decoder, out: [] $T) -> samples: int, Opus_Error
#modify { return T == float32 || T == s16, "opus.conceal: takes [] float32 or [] s16 samples"; } {
    if !d.handle return 0, not_open("conceal", "Opus_Decoder", "open_opus_decoder");
    error := check_duration("conceal", out.count / d.channels, d.sample_rate);
    if error.kind return 0, error;
    #if T == float32 n := C.opus_decode_float(d.handle, null, 0, out.data, xx (out.count / d.channels), 0);
    else             n := C.opus_decode(d.handle, null, 0, out.data, xx (out.count / d.channels), 0);
    if n < 0 return 0, opus_error(n, "opus.conceal");
    return n, .{};
}

// Rebuilds a lost packet from the forward error correction data in the packet after it, `next`, which must then be
// decoded normally too. `out` must be exactly the lost packet's length. When `next` carries no FEC data (see
// [packet_info]'s `has_fec`), this conceals instead, as [conceal] does. Returns samples per channel.
decode_fec :: (d: *Opus_Decoder, next: [] u8, out: [] $T) -> samples: int, Opus_Error
#modify { return T == float32 || T == s16, "opus.decode_fec: takes [] float32 or [] s16 samples"; } {
    if !d.handle return 0, not_open("decode_fec", "Opus_Decoder", "open_opus_decoder");
    if !next.count return 0, bad_arg("opus.decode_fec: `next` is empty; FEC data comes from the packet after the lost one");
    error := check_duration("decode_fec", out.count / d.channels, d.sample_rate);
    if error.kind return 0, error;
    #if T == float32 n := C.opus_decode_float(d.handle, next.data, xx next.count, out.data, xx (out.count / d.channels), 1);
    else             n := C.opus_decode(d.handle, next.data, xx next.count, out.data, xx (out.count / d.channels), 1);
    if n < 0 return 0, opus_error(n, "opus.decode_fec");
    return n, .{};
}

// Scales all output by `db` decibels, -128 to 128, as Ogg Opus's output gain does.
set_gain :: (d: *Opus_Decoder, db: float) -> Opus_Error {
    if db < -128 || db > 128 return bad_arg(tprint("opus.set_gain: % dB is outside -128 to 128", db));
    return set(d, C.OPUS_SET_GAIN_REQUEST, round_to_int(db * 256), "set_gain");
}

// How many samples per channel the last packet decoded to, or the last [conceal] made. Asserts on a zero value, as do
// the other getters below.
last_packet_duration :: (d: Opus_Decoder) -> samples: int { return get(d, C.OPUS_GET_LAST_PACKET_DURATION_REQUEST, "last_packet_duration"); } @UseResult

// The range coder's final state after the last packet: equal to the encoder's [final_range] for the same packet.
final_range :: (d: Opus_Decoder) -> u32 { return cast,no_check(u32) get(d, C.OPUS_GET_FINAL_RANGE_REQUEST, "final_range"); } @UseResult

// The pitch of the last frame, in Hz, or 0 if it wasn't voiced. SILK and hybrid packets only.
pitch_hz :: (d: Opus_Decoder) -> float {
    period := get(d, C.OPUS_GET_PITCH_REQUEST, "pitch_hz");
    if period <= 0 return 0;
    return 48000.0 / period; // opus reports the period at 48 kHz, whatever the output rate
} @UseResult

// Forgets everything decoded so far, as if newly opened. Use it after a seek, or between unrelated streams.
reset :: (d: *Opus_Decoder) -> Opus_Error {
    if !d.handle return not_open("reset", "Opus_Decoder", "open_opus_decoder");
    return opus_error(C.opus_shim_decoder_reset(d.handle), "opus.reset");
}

// ---- Packets -------------------------------------------------------------------------------------------------

// What a packet's first byte (its TOC, RFC 6716 section 3.1) and frame count say about it.
Opus_Packet_Info :: struct {
    mode: Opus_Mode;
    bandwidth: Opus_Bandwidth;
    channels: int;          // 1 or 2: how it was coded. A decoder can still give either.
    frames: int;            // 1 to 48.
    frame_samples: int;     // Samples per channel of one frame, at 48 kHz.
    samples: int;           // Samples per channel of the whole packet, at 48 kHz.
    has_fec: bool;          // Carries forward error correction data for the packet before, for [decode_fec].
}

// Reads a packet's header. Fails with `.INVALID_PACKET` for an empty or malformed packet.
//
// ```jai
// // TOC 0xFC: configuration 31 (CELT, fullband, 20 ms), stereo, one frame. RFC 6716, table 2.
// info, error := packet_info(u8.[0xFC, 0x00]);
// assert(!error.kind && info.mode == .CELT && info.bandwidth == .FULLBAND);
// assert(info.channels == 2 && info.frames == 1 && info.samples == 960);
// ```
packet_info :: (packet: [] u8) -> Opus_Packet_Info, Opus_Error {
    if !packet.count return .{}, .{kind = .INVALID_PACKET, code = C.OPUS_INVALID_PACKET, message = "opus.packet_info: an empty packet"};
    frames := C.opus_packet_get_nb_frames(packet.data, xx packet.count);
    if frames < 0 return .{}, opus_error(frames, "opus.packet_info");
    samples := C.opus_packet_get_nb_samples(packet.data, xx packet.count, 48000);
    if samples < 0 return .{}, opus_error(samples, "opus.packet_info");
    info: Opus_Packet_Info;
    config := packet[0] >> 3;
    info.mode = ifx config < 12 then .SILK else ifx config < 16 then .HYBRID else .CELT;
    info.bandwidth = cast(Opus_Bandwidth) C.opus_packet_get_bandwidth(packet.data);
    info.channels = C.opus_packet_get_nb_channels(packet.data);
    info.frames = frames;
    info.frame_samples = C.opus_packet_get_samples_per_frame(packet.data, 48000);
    info.samples = samples;
    info.has_fec = C.opus_packet_has_lbrr(packet.data, xx packet.count) > 0;
    return info, .{};
} @UseResult

// Samples per channel in a frame of `milliseconds` at `sample_rate`, or 0 if Opus has no such frame. Opus frames last
// 2.5, 5, 10, 20, 40, 60, 80, 100 or 120 ms.
//
// ```jai
// assert(frame_samples(20, 48000) == 960);
// assert(frame_samples(2.5, 8000) == 20);
// assert(frame_samples(15, 48000) == 0);
// ```
frame_samples :: (milliseconds: float64, sample_rate := 48000) -> int {
    for FRAME_TENTHS_OF_MS if abs(milliseconds * 10 - it) < 0.001 return sample_rate * it / 10000;
    return 0;
} @UseResult

FRAME_TENTHS_OF_MS :: int.[25, 50, 100, 200, 400, 600, 800, 1000, 1200];

// Joins packets into one, frame by frame, from `context.allocator`, which you free. They must share mode, bandwidth,
// frame size and channel count, and total 120 ms or less. Decoding the result gives exactly what decoding them in turn
// would.
merge_packets :: (packets: [] [] u8) -> [] u8, Opus_Error {
    state := cast(*C.OpusRepacketizer) alloc(C.opus_repacketizer_get_size());
    defer free(state);
    C.opus_repacketizer_init(state);
    total := 0;
    for packets {
        code := C.opus_repacketizer_cat(state, it.data, xx it.count);
        if code != C.OPUS_OK return .{}, opus_error(code, tprint("opus.merge_packets: packet %", it_index));
        total += it.count;
    }
    buffer := NewArray(total + 3 * C.opus_repacketizer_get_nb_frames(state) + 8, u8, initialized = false);
    n := C.opus_repacketizer_out(state, buffer.data, xx buffer.count);
    if n < 0 { array_free(buffer); return .{}, opus_error(n, "opus.merge_packets"); }
    buffer.count = n;
    return buffer, .{};
}

// Splits a packet into one packet per frame, each from `context.allocator`; free them with [free_packets].
split_packet :: (packet: [] u8) -> [] [] u8, Opus_Error {
    state := cast(*C.OpusRepacketizer) alloc(C.opus_repacketizer_get_size());
    defer free(state);
    C.opus_repacketizer_init(state);
    code := C.opus_repacketizer_cat(state, packet.data, xx packet.count);
    if code != C.OPUS_OK return .{}, opus_error(code, "opus.split_packet");
    frames := C.opus_repacketizer_get_nb_frames(state);
    result := NewArray(frames, [] u8);
    for 0..frames - 1 {
        buffer := NewArray(packet.count + 3, u8, initialized = false);
        n := C.opus_repacketizer_out_range(state, xx it, xx (it + 1), buffer.data, xx buffer.count);
        if n < 0 {
            array_free(buffer);
            result.count = it;
            free_packets(result);
            return .{}, opus_error(n, "opus.split_packet");
        }
        buffer.count = n;
        result[it] = buffer;
    }
    return result, .{};
}

// Frees what [split_packet] returned.
free_packets :: (packets: [] [] u8) {
    for packets array_free(it);
    array_free(packets);
}

// Pads a packet to `size` bytes, from `context.allocator`, without changing what it decodes to: for constant-size
// transports. Fails if `size` is smaller than the packet.
pad_packet :: (packet: [] u8, size: int) -> [] u8, Opus_Error {
    if size < packet.count return .{}, bad_arg(tprint("opus.pad_packet: % bytes is smaller than the packet's %", size, packet.count));
    buffer := NewArray(size, u8, initialized = false);
    memcpy(buffer.data, packet.data, packet.count);
    code := C.opus_packet_pad(buffer.data, xx packet.count, xx size);
    if code != C.OPUS_OK { array_free(buffer); return .{}, opus_error(code, "opus.pad_packet"); }
    return buffer, .{};
}

// Removes padding from a packet, from `context.allocator`. The result decodes to the same audio.
unpad_packet :: (packet: [] u8) -> [] u8, Opus_Error {
    buffer := array_copy(packet);
    n := C.opus_packet_unpad(buffer.data, xx buffer.count);
    if n < 0 { array_free(buffer); return .{}, opus_error(n, "opus.unpad_packet"); }
    buffer.count = n;
    return buffer, .{};
}

// ---- Multistream: surround -----------------------------------------------------------------------------------

// An encoder for up to 255 channels, as several Opus streams in one packet: each stream codes one channel, or a pair
// ("coupled"). Make one with [open_surround_encoder], which knows the standard layouts, or [open_multistream_encoder];
// release it with [close].
Opus_Multistream_Encoder :: struct {
    handle: *C.OpusMSEncoder;
    sample_rate: int;
    channels: int;
    streams: int;
    coupled_streams: int;
    mapping_family: int;   // 0, 1 (Vorbis order, up to 8 channels), 2 (ambisonics) or 255 (none); -1 if made by hand.
    mapping: [255] u8;     // For each channel, the stream channel it goes to; only `channels` of these are used.
    application: Opus_Application;
}

// Makes a surround encoder for a standard layout. Mapping family 1 takes 1 to 8 channels in Vorbis order: mono; L R;
// L C R; FL FR RL RR; FL C FR RL RR; 5.1 as FL C FR RL RR LFE; 6.1; 7.1. Family 0 is plain mono or stereo, and 255
// gives each channel a stream of its own. The chosen streams and mapping are in the result, for an Ogg header.
open_surround_encoder :: (sample_rate: int, channels: int, mapping_family := 1, application := Opus_Application.AUDIO, options := Opus_Encoder_Options.{}) -> Opus_Multistream_Encoder, Opus_Error {
    error := check_rate_and_channels("open_surround_encoder", sample_rate, channels, 255);
    if error.kind return .{}, error;
    e: Opus_Multistream_Encoder;
    streams, coupled, code: s32;
    e.handle = C.opus_multistream_surround_encoder_create(xx sample_rate, xx channels, xx mapping_family, *streams, *coupled, e.mapping.data, xx application, *code);
    if !e.handle return .{}, opus_error(code, tprint("opus.open_surround_encoder: % channels in mapping family %", channels, mapping_family));
    e.sample_rate, e.channels, e.streams, e.coupled_streams = sample_rate, channels, streams, coupled;
    e.mapping_family = mapping_family;
    e.application = application;
    error = configure_any(*e, options);
    if error.kind { close(*e); return .{}, error; }
    return e, .{};
} @Opens

// Makes a multistream encoder with a mapping of your own: `mapping[c]` is the stream channel input channel `c` goes to,
// where the first `2 * coupled_streams` stream channels are the coupled pairs, then one per uncoupled stream, and 255
// means silence.
open_multistream_encoder :: (sample_rate: int, channels: int, streams: int, coupled_streams: int, mapping: [] u8, application := Opus_Application.AUDIO, options := Opus_Encoder_Options.{}) -> Opus_Multistream_Encoder, Opus_Error {
    error := check_rate_and_channels("open_multistream_encoder", sample_rate, channels, 255);
    if error.kind return .{}, error;
    if mapping.count != channels return .{}, bad_arg(tprint("opus.open_multistream_encoder: % mapping entries for % channels", mapping.count, channels));
    code: s32;
    e: Opus_Multistream_Encoder;
    e.handle = C.opus_multistream_encoder_create(xx sample_rate, xx channels, xx streams, xx coupled_streams, mapping.data, xx application, *code);
    if !e.handle return .{}, opus_error(code, "opus.open_multistream_encoder");
    e.sample_rate, e.channels, e.streams, e.coupled_streams, e.mapping_family = sample_rate, channels, streams, coupled_streams, -1;
    memcpy(e.mapping.data, mapping.data, channels);
    e.application = application;
    error = configure_any(*e, options);
    if error.kind { close(*e); return .{}, error; }
    return e, .{};
} @Opens

// Frees a multistream encoder, and zeroes it. Safe twice, and on a zero or failed value.
close :: (e: *Opus_Multistream_Encoder) {
    if e.handle C.opus_multistream_encoder_destroy(e.handle);
    e.* = .{};
}

// Encodes one frame of interleaved samples into `out`, as for a single stream, and returns the packet's size. 4000
// bytes per stream always holds a packet.
encode :: (e: *Opus_Multistream_Encoder, pcm: [] float32, out: [] u8) -> bytes: int, Opus_Error {
    frame, error := check_frame(e, "encode", pcm.count, out.count);
    if error.kind return 0, error;
    n := C.opus_multistream_encode_float(e.handle, pcm.data, xx frame, out.data, xx min(out.count, S32_MAX));
    if n < 0 return 0, opus_error(n, "opus.encode");
    return n, .{};
}

// The same, from 16-bit samples.
encode :: (e: *Opus_Multistream_Encoder, pcm: [] s16, out: [] u8) -> bytes: int, Opus_Error {
    frame, error := check_frame(e, "encode", pcm.count, out.count);
    if error.kind return 0, error;
    n := C.opus_multistream_encode(e.handle, pcm.data, xx frame, out.data, xx min(out.count, S32_MAX));
    if n < 0 return 0, opus_error(n, "opus.encode");
    return n, .{};
}

// Encodes one frame into a packet from `context.allocator`, which you free. Empty on failure.
encode :: (e: *Opus_Multistream_Encoder, pcm: [] $T) -> packet: [] u8, Opus_Error
#modify { return T == float32 || T == s16, "opus.encode: takes [] float32 or [] s16 samples"; } {
    buffer := NewArray(MAX_PACKET * max(e.streams, 1), u8, initialized = false,, temp);
    n, error := encode(e, pcm, buffer);
    if error.kind return .{}, error;
    return array_copy(array_view(buffer, 0, n)), .{};
}

// Sets every option at once, for all streams. Stops at the first one opus refuses.
configure :: (e: *Opus_Multistream_Encoder, options: Opus_Encoder_Options) -> Opus_Error { return configure_any(e, options); }
// Sets the total bitrate for all streams, in bits per second, or OPUS_BITRATE_AUTO or OPUS_BITRATE_MAX.
set_bitrate :: (e: *Opus_Multistream_Encoder, bits_per_second: int) -> Opus_Error { return set(e, C.OPUS_SET_BITRATE_REQUEST, bits_per_second, "set_bitrate"); }
// As for [Opus_Encoder], for every stream.
set_complexity :: (e: *Opus_Multistream_Encoder, complexity: int) -> Opus_Error { return set(e, C.OPUS_SET_COMPLEXITY_REQUEST, complexity, "set_complexity"); }
// As for [Opus_Encoder], for every stream.
set_vbr :: (e: *Opus_Multistream_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_VBR_REQUEST, xx on, "set_vbr"); }
// As for [Opus_Encoder], for every stream.
set_inband_fec :: (e: *Opus_Multistream_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_INBAND_FEC_REQUEST, xx on, "set_inband_fec"); }
// As for [Opus_Encoder], for every stream.
set_packet_loss_percent :: (e: *Opus_Multistream_Encoder, percent: int) -> Opus_Error { return set(e, C.OPUS_SET_PACKET_LOSS_PERC_REQUEST, percent, "set_packet_loss_percent"); }
// As for [Opus_Encoder], for every stream.
set_dtx :: (e: *Opus_Multistream_Encoder, on: bool) -> Opus_Error { return set(e, C.OPUS_SET_DTX_REQUEST, xx on, "set_dtx"); }

// The total bitrate in use. Asserts on a zero value, as does [lookahead].
bitrate :: (e: Opus_Multistream_Encoder) -> int { return get(e, C.OPUS_GET_BITRATE_REQUEST, "bitrate"); } @UseResult
// How many samples per channel the output lags the input: see [lookahead] for [Opus_Encoder].
lookahead :: (e: Opus_Multistream_Encoder) -> samples: int { return get(e, C.OPUS_GET_LOOKAHEAD_REQUEST, "lookahead"); } @UseResult

// Forgets everything heard so far, keeping the settings.
reset :: (e: *Opus_Multistream_Encoder) -> Opus_Error {
    if !e.handle return not_open("reset", "Opus_Multistream_Encoder", "open_surround_encoder");
    return opus_error(C.opus_shim_ms_encoder_reset(e.handle), "opus.reset");
}

// A decoder for multistream packets. Make one with [open_multistream_decoder], with the stream layout the encoder
// reported (an Ogg Opus header carries it); release it with [close].
Opus_Multistream_Decoder :: struct {
    handle: *C.OpusMSDecoder;
    sample_rate: int;
    channels: int;
    streams: int;
    coupled_streams: int;
}

// Makes a multistream decoder. `mapping[c]` says which stream channel output channel `c` comes from, as for
// [open_multistream_encoder], so an encoder's `streams`, `coupled_streams` and `mapping` give back its channels.
open_multistream_decoder :: (sample_rate: int, channels: int, streams: int, coupled_streams: int, mapping: [] u8) -> Opus_Multistream_Decoder, Opus_Error {
    error := check_rate_and_channels("open_multistream_decoder", sample_rate, channels, 255);
    if error.kind return .{}, error;
    if mapping.count != channels return .{}, bad_arg(tprint("opus.open_multistream_decoder: % mapping entries for % channels", mapping.count, channels));
    code: s32;
    handle := C.opus_multistream_decoder_create(xx sample_rate, xx channels, xx streams, xx coupled_streams, mapping.data, *code);
    if !handle return .{}, opus_error(code, "opus.open_multistream_decoder");
    return .{handle = handle, sample_rate = sample_rate, channels = channels, streams = streams, coupled_streams = coupled_streams}, .{};
} @Opens

// Frees a multistream decoder, and zeroes it. Safe twice, and on a zero or failed value.
close :: (d: *Opus_Multistream_Decoder) {
    if d.handle C.opus_multistream_decoder_destroy(d.handle);
    d.* = .{};
}

// Decodes one packet into `out`, interleaved, as for [Opus_Decoder]. An empty packet means a lost one.
decode :: (d: *Opus_Multistream_Decoder, packet: [] u8, out: [] float32) -> samples: int, Opus_Error {
    if !d.handle return 0, not_open("decode", "Opus_Multistream_Decoder", "open_multistream_decoder");
    n := C.opus_multistream_decode_float(d.handle, ifx packet.count then packet.data else null, xx packet.count, out.data, xx (out.count / d.channels), 0);
    if n < 0 return 0, opus_error(n, "opus.decode");
    return n, .{};
}

// The same, to 16-bit samples.
decode :: (d: *Opus_Multistream_Decoder, packet: [] u8, out: [] s16) -> samples: int, Opus_Error {
    if !d.handle return 0, not_open("decode", "Opus_Multistream_Decoder", "open_multistream_decoder");
    n := C.opus_multistream_decode(d.handle, ifx packet.count then packet.data else null, xx packet.count, out.data, xx (out.count / d.channels), 0);
    if n < 0 return 0, opus_error(n, "opus.decode");
    return n, .{};
}

// Scales all output by `db` decibels, -128 to 128.
set_gain :: (d: *Opus_Multistream_Decoder, db: float) -> Opus_Error {
    if db < -128 || db > 128 return bad_arg(tprint("opus.set_gain: % dB is outside -128 to 128", db));
    return set(d, C.OPUS_SET_GAIN_REQUEST, round_to_int(db * 256), "set_gain");
}

// Forgets everything decoded so far.
reset :: (d: *Opus_Multistream_Decoder) -> Opus_Error {
    if !d.handle return not_open("reset", "Opus_Multistream_Decoder", "open_multistream_decoder");
    return opus_error(C.opus_shim_ms_decoder_reset(d.handle), "opus.reset");
}

#scope_module

OPUS_AUTO :: -1000;

opus_error :: (code: s32, doing: string) -> Opus_Error {
    if code >= 0 return .{};
    kind: Opus_Error_Kind;
    if code == {
        case C.OPUS_BAD_ARG;          kind = .BAD_ARG;
        case C.OPUS_BUFFER_TOO_SMALL; kind = .BUFFER_TOO_SMALL;
        case C.OPUS_INTERNAL_ERROR;   kind = .INTERNAL;
        case C.OPUS_INVALID_PACKET;   kind = .INVALID_PACKET;
        case C.OPUS_UNIMPLEMENTED;    kind = .UNIMPLEMENTED;
        case C.OPUS_INVALID_STATE;    kind = .INVALID_STATE;
        case C.OPUS_ALLOC_FAIL;       kind = .ALLOC_FAIL;
        case;                         kind = .INTERNAL;
    }
    return .{kind = kind, code = code, message = tprint("%: %", doing, to_string(C.opus_strerror(code)))};
}

bad_arg :: (message: string) -> Opus_Error { return .{kind = .BAD_ARG, message = message}; }

not_open :: (procedure: string, type: string, opener: string) -> Opus_Error {
    return .{kind = .NOT_OPEN, message = tprint("opus.%: this % isn't open; get one from %", procedure, type, opener)};
}

check_rate_and_channels :: (procedure: string, sample_rate: int, channels: int, max_channels: int) -> Opus_Error {
    if !array_find(OPUS_SAMPLE_RATES, sample_rate)
        return bad_arg(tprint("opus.%: Opus runs at 8000, 12000, 16000, 24000 or 48000 Hz, not %; resample first", procedure, sample_rate));
    if channels < 1 || channels > max_channels
        return bad_arg(tprint("opus.%: % channels; this takes 1 to %", procedure, channels, max_channels));
    return .{};
}

check_duration :: (procedure: string, samples: int, sample_rate: int) -> Opus_Error {
    for FRAME_TENTHS_OF_MS if samples * 10000 == sample_rate * it return .{};
    return bad_arg(tprint("opus.%: % samples per channel isn't a frame Opus has at % Hz; frames last 2.5, 5, 10, 20, 40, 60, 80, 100 or 120 ms, so 20 ms is % samples", procedure, samples, sample_rate, sample_rate / 50));
}

check_frame :: (e: *$E, procedure: string, values: int, out_bytes: int) -> frame: int, Opus_Error {
    if !e.handle return 0, not_open(procedure, tprint("%", E), "its open_* procedure");
    if values % e.channels return 0, bad_arg(tprint("opus.%: % samples don't divide into % channels", procedure, values, e.channels));
    frame := values / e.channels;
    error := check_duration(procedure, frame, e.sample_rate);
    if error.kind return 0, error;
    if out_bytes < 2 return 0, .{kind = .BUFFER_TOO_SMALL, code = C.OPUS_BUFFER_TOO_SMALL, message = tprint("opus.%: % bytes can't hold a packet", procedure, out_bytes)};
    return frame, .{};
}

set :: (x: *$T, request: s32, value: int, procedure: string) -> Opus_Error {
    if !x.handle return not_open(procedure, tprint("%", T), "its open_* procedure");
    if value < S32_MIN || value > S32_MAX return bad_arg(tprint("opus.%: % is out of range", procedure, value));
    #if T == Opus_Encoder                  code := C.opus_shim_encoder_set(x.handle, request, xx value);
    else #if T == Opus_Decoder             code := C.opus_shim_decoder_set(x.handle, request, xx value);
    else #if T == Opus_Multistream_Encoder code := C.opus_shim_ms_encoder_set(x.handle, request, xx value);
    else #if T == Opus_Multistream_Decoder code := C.opus_shim_ms_decoder_set(x.handle, request, xx value);
    else #assert(false, "opus.set: unknown handle type");
    if code != C.OPUS_OK {
        error := opus_error(code, tprint("opus.%(%)", procedure, value));
        return error;
    }
    return .{};
}

get :: (x: $T, request: s32, procedure: string) -> int {
    assert(x.handle != null, "opus.%: this % isn't open", procedure, T);
    value: s32;
    #if T == Opus_Encoder                  code := C.opus_shim_encoder_get(x.handle, request, *value);
    else #if T == Opus_Decoder             code := C.opus_shim_decoder_get(x.handle, request, *value);
    else #if T == Opus_Multistream_Encoder code := C.opus_shim_ms_encoder_get(x.handle, request, *value);
    else #if T == Opus_Multistream_Decoder code := C.opus_shim_ms_decoder_get(x.handle, request, *value);
    else #assert(false, "opus.get: unknown handle type");
    assert(code == C.OPUS_OK, "opus.%: %", procedure, to_string(C.opus_strerror(code)));
    return value;
}

configure_any :: (e: *$E, o: Opus_Encoder_Options) -> Opus_Error {
    error: Opus_Error;
    attempt :: (request: s32, value: int, name: string) #expand {
        if !`error.kind `error = set(`e, request, value, name);
    }
    attempt(C.OPUS_SET_BITRATE_REQUEST, o.bitrate, "configure: bitrate");
    attempt(C.OPUS_SET_COMPLEXITY_REQUEST, o.complexity, "configure: complexity");
    attempt(C.OPUS_SET_VBR_REQUEST, xx o.vbr, "configure: vbr");
    attempt(C.OPUS_SET_VBR_CONSTRAINT_REQUEST, xx o.constrained_vbr, "configure: constrained_vbr");
    attempt(C.OPUS_SET_INBAND_FEC_REQUEST, xx o.inband_fec, "configure: inband_fec");
    attempt(C.OPUS_SET_PACKET_LOSS_PERC_REQUEST, o.packet_loss_percent, "configure: packet_loss_percent");
    attempt(C.OPUS_SET_DTX_REQUEST, xx o.dtx, "configure: dtx");
    attempt(C.OPUS_SET_SIGNAL_REQUEST, xx o.signal, "configure: signal");
    attempt(C.OPUS_SET_MAX_BANDWIDTH_REQUEST, xx o.max_bandwidth, "configure: max_bandwidth");
    attempt(C.OPUS_SET_BANDWIDTH_REQUEST, xx o.bandwidth, "configure: bandwidth");
    attempt(C.OPUS_SET_FORCE_CHANNELS_REQUEST, ifx o.force_channels == 0 then OPUS_AUTO else o.force_channels, "configure: force_channels");
    attempt(C.OPUS_SET_LSB_DEPTH_REQUEST, o.lsb_depth, "configure: lsb_depth");
    attempt(C.OPUS_SET_PREDICTION_DISABLED_REQUEST, xx o.prediction_disabled, "configure: prediction_disabled");
    attempt(C.OPUS_SET_PHASE_INVERSION_DISABLED_REQUEST, xx o.phase_inversion_disabled, "configure: phase_inversion_disabled");
    return error;
}

round_to_int :: (x: float64) -> int { return cast(int) floor(x + 0.5); }
