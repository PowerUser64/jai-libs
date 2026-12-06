// soxr, the SoX Resampler: high-quality sample-rate conversion. [resample] converts audio held in memory in one call;
// a [Soxr_Resampler] converts a stream piece by piece, with fixed buffers for real-time use, and
// [open_variable_resampler] makes one whose rate can glide while it runs.
//
// ```jai
// sawtooth: [44100] float32; // one second at 44.1 kHz
// for *sawtooth it.* = (it_index % 100) / 100.0 - 0.5;
// out, error := resample(sawtooth, 44100, 48000);
// defer array_free(out);
// assert(error == "" && out.count == 48000);
// ```
//
// Memory: soxr allocates its filters and buffers with `malloc`, not `context.allocator`, and frees them in [close];
// whatever this module hands you is either your own buffer or comes from `context.allocator`.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "soxr/c";`, which is the module this one
// uses, so `r.handle` passes straight to it.

#import "Basic";
#import "Math";
#import "String";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// Which of soxr's filter recipes to use: the five qualities of SoX, and the precisions between. The more bits, the
// lower the aliasing and noise, and the more work. Each recipe's stopband attenuation, how far it suppresses what
// can't be represented at the new rate, is about 6.02 dB per bit:
//
// | Recipe | Bits | Attenuation | |
// |---|---|---|---|
// | `.QUICK` | | none | Cubic interpolation, with no filter |
// | `.LOW` | 16 | 96 dB | A wide rolloff: keeps about two thirds of the band |
// | `.MEDIUM` | 16 | 96 dB | A medium rolloff |
// | `.BITS_16` | 16 | 96 dB | |
// | `.HIGH` | 20 | 120 dB | soxr's default, and this module's |
// | `.BITS_24` | 24 | 144 dB | |
// | `.VERY_HIGH` | 28 | 168 dB | |
// | `.BITS_32` | 32 | 192 dB | |
//
// Up to 20 bits, soxr filters in 32-bit floats; above, in 64-bit ones.
Soxr_Quality :: enum u8 {
    QUICK :: 0;
    LOW :: 1;
    MEDIUM :: 2;
    BITS_16 :: 3;
    HIGH :: 4;
    BITS_24 :: 5;
    VERY_HIGH :: 6;
    BITS_32 :: 7;
}

// The filter's phase response. `.LINEAR` shifts no frequency against another, and rings before and after a transient;
// soxr then lines its output up exactly with its input. `.MINIMUM` rings only after a transient, at the cost of a phase
// shift that varies with frequency; `.INTERMEDIATE` is between.
Soxr_Phase :: enum u8 {
    LINEAR;
    INTERMEDIATE;
    MINIMUM;
}

// The type of each sample in a buffer: `float32` and `float64` from -1 to 1, `s32` and `s16` full scale. It's
// the type of the slices given to [process], so `[] s16` is `.INT16`.
Soxr_Data_Type :: enum u8 {
    FLOAT32 :: 0;
    FLOAT64 :: 1;
    INT32 :: 2;
    INT16 :: 3;
}

// How a [Soxr_Resampler] converts. The defaults are soxr's: 20 bits, linear phase, float32 in and out.
Soxr_Options :: struct {
    quality := Soxr_Quality.HIGH;
    phase := Soxr_Phase.LINEAR;
    steep := false; // A narrower transition band, so the passband reaches about 99% of Nyquist, with longer filters.
    input_type := Soxr_Data_Type.FLOAT32;
    output_type := Soxr_Data_Type.FLOAT32;
    gain := 1.0; // Linear, applied while converting. Integer output that would overflow is clipped: see [clips].
    dither := true; // Adds TPDF dither when rounding to `.INT16` output, as soxr does by default. Ignored otherwise.
}

// soxr's version, such as "0.1.3". Static.
soxr_version :: () -> string {
    text := to_string(C.soxr_version());
    prefix :: "libsoxr-";
    if begins_with(text, prefix) advance(*text, prefix.count);
    return text;
} @UseResult

// Converts interleaved audio held in memory from `input_rate` to `output_rate`, and returns all of it: about
// `input.count * output_rate / input_rate` samples, rounded to whole frames, aligned in time with the input. The
// output has the input's type, and comes from `context.allocator`; free it with `array_free`.
//
// Fails on a rate that isn't positive and finite, a channel count below 1, or an input that doesn't divide into
// `channels`.
//
// ```jai
// stereo: [2 * 300] s16; // 300 frames of silence
// out, error := resample(stereo, 48000, 16000, channels = 2, quality = .VERY_HIGH);
// defer array_free(out);
// assert(error == "" && out.count == 2 * 100);
//
// _, bad := resample(stereo, 48000, 0);
// assert(bad != "");
// ```
resample :: (input: [] $T, input_rate: float64, output_rate: float64, channels := 1, quality := Soxr_Quality.HIGH, phase := Soxr_Phase.LINEAR) -> [] T, error: string
#modify {
    return is_sample_type(T), "soxr.resample: samples must be float32, float64, s32 or s16";
}

{
    options: Soxr_Options;
    options.quality = quality;
    options.phase = phase;
    options.input_type = data_type_of(T);
    options.output_type = options.input_type;
    options.dither = false; // So that one-shot results are repeatable.
    r, error := open_resampler(input_rate, output_rate, channels, options);
    defer close(*r);
    if error return .[], replace_prefix(error, "soxr.open_resampler", "soxr.resample");
    if input.count % channels return .[], tprint("soxr.resample: % samples don't divide into % channels", input.count, channels);

    output: [..] T;
    expected := cast(int) ceil(cast(float64) (input.count / channels) * output_rate / input_rate) + 1;
    array_reserve(*output, expected * channels);
    error = process(*r, input, *output);
    if !error error = flush(*r, *output);
    if error {
        array_free(output);
        return .[], replace_prefix(error, "soxr.process", "soxr.resample");
    }
    return output, "";
} @UseResult

// A stream being resampled: [open_resampler] or [open_variable_resampler], any number of [process] calls, then
// [flush] for the end of the stream, with [close] at the end. The size of the pieces makes no difference to the
// result.
//
// Don't share one between threads. Separate ones may run on separate threads.
//
// ```jai
// r, error := open_resampler(48000, 44100);
// defer close(*r);
// assert(error == "");
//
// silence: [480] float32;
// out: [..] float32;
// defer array_free(out);
// for 1..100 assert(process(*r, silence, *out) == "");
// assert(flush(*r, *out) == "");
// assert(out.count == 44100);
// ```
Soxr_Resampler :: struct {
    handle: *C.soxr;
    channels: int;
    input_type: Soxr_Data_Type;
    output_type: Soxr_Data_Type;
    io_ratio: float64; // Input rate over output rate. For a variable-rate one, the last given to [set_io_ratio].
    max_io_ratio: float64; // The largest [set_io_ratio] takes. The same as `io_ratio` for a fixed rate.
    variable_rate: bool;
    ended: bool; // [flush] has been called since opening or [reset].
}

// Makes a resampler from `input_rate` to `output_rate`, in hertz or any unit as long as it's the same for both. Pair
// it with [close], which is safe even when this fails. Fails on a rate that isn't positive and finite, a channel count
// below 1, or options soxr refuses, with soxr's reason.
open_resampler :: (input_rate: float64, output_rate: float64, channels := 1, options := Soxr_Options.{}) -> Soxr_Resampler, error: string {
    error := check_rates(input_rate, output_rate, "open_resampler");
    if error return .{}, error;
    return create(input_rate, output_rate, channels, options, false, "open_resampler");
} @Opens

// Makes a resampler whose ratio can change while it runs, with [set_io_ratio], for effects such as varispeed,
// scratching, or keeping two clocks in step. The ratio is input rate over output rate: 2 plays twice as fast, taking
// two input frames for each output frame, and 0.5 half as fast. It starts at 1, and may be anything above 0 up to
// `max_io_ratio`.
//
// soxr uses its own filter for this, whatever `options.quality`, `.phase` and `.steep` say. Pair it with [close], which
// is safe even when this fails.
//
// ```jai
// r, error := open_variable_resampler(max_io_ratio = 4);
// defer close(*r);
// assert(error == "");
// assert(set_io_ratio(*r, 2) == "");
// assert(set_io_ratio(*r, 8) != ""); // beyond the maximum
// ```
open_variable_resampler :: (max_io_ratio: float64, channels := 1, options := Soxr_Options.{}) -> Soxr_Resampler, error: string {
    if !(max_io_ratio >= 1 && max_io_ratio <= 1 << 20) {
        return .{}, tprint("soxr.open_variable_resampler: max_io_ratio must be from 1 to 1048576, not %", max_io_ratio);
    }
    r, error := create(max_io_ratio, 1, channels, options, true, "open_variable_resampler");
    if error return r, error;
    // The first ratio set is taken at once; later ones glide.
    error = set_io_ratio(*r, 1);
    if error close(*r);
    return r, error;
} @Opens

// Frees what a [Soxr_Resampler] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (r: *Soxr_Resampler) {
    if r.handle C.soxr_delete(r.handle);
    r.* = .{};
}

// Resamples as much of `input` as fits in `output`, both interleaved, and returns the part of `output` written and how
// many samples of `input` were used. Call it again with the rest of the input, and an empty slice once the input runs
// out to collect what soxr still holds, before [flush]. Nothing is allocated, which suits a real-time thread.
//
// The slices' types must be those the resampler was opened with, and their counts whole frames. `used` may be less
// than `input.count` when `output` is small; soxr also holds some input back, so the output lags the input by the
// filter's length until [flush].
//
// ```jai
// r := open_resampler(44100, 22050);
// defer close(*r);
// input: [1000] float32;
// buffer: [256] float32;
// rest: [] float32 = input;
// total := 0;
// while rest.count {
//     written, used, error := process(*r, rest, buffer);
//     assert(error == "");
//     total += written.count;
//     rest.data += used;
//     rest.count -= used;
// }
// while true {
//     written, error := flush(*r, buffer);
//     assert(error == "");
//     if !written.count break;
//     total += written.count;
// }
// assert(total == 500);
// ```
process :: (r: *Soxr_Resampler, input: [] $I, output: [] $O) -> written: [] O, used: int, error: string
#modify {
    return is_sample_type(I) && is_sample_type(O), "soxr.process: samples must be float32, float64, s32 or s16";
}

{
    error := check_call(r, data_type_of(I), data_type_of(O), input.count, "process");
    if error return .[], 0, error;
    if output.count % r.channels return .[], 0, tprint("soxr.process: an output of % samples doesn't divide into % channels", output.count, r.channels);

    empty: O; // A null input pointer would tell soxr the input has ended.
    in := ifx input.count then cast(*void) input.data else cast(*void) *empty;
    out := ifx output.count then cast(*void) output.data else cast(*void) *empty;
    idone, odone: u64;
    c_error := C.soxr_process(r.handle, in, cast(u64) (input.count / r.channels), *idone, out, cast(u64) (output.count / r.channels), *odone);
    if c_error return .[], 0, soxr_error("process", c_error);
    written := array_view(output, 0, cast(int) odone * r.channels);
    return written, cast(int) idone * r.channels, "";
}

// Resamples all of `input`, appending all the output soxr can give for it so far to `output`. This allocates as the
// array grows; for a real-time thread, use the overload taking an output slice.
process :: (r: *Soxr_Resampler, input: [] $I, output: *[..] $O) -> error: string
#modify {
    return is_sample_type(I) && is_sample_type(O), "soxr.process: samples must be float32, float64, s32 or s16";
}

{
    error := check_call(r, data_type_of(I), data_type_of(O), input.count, "process");
    if error return error;

    empty: I;
    in := ifx input.count then cast(*void) input.data else cast(*void) *empty;
    // Given no `idone`, soxr takes all the input at once and keeps what doesn't fit in the output for the next call.
    frames := input.count / r.channels;
    while true {
        room := cast(int) ceil(frames / r.io_ratio) + 64;
        start := output.count;
        array_resize(output, start + room * r.channels, initialize = false);
        odone: u64;
        c_error := C.soxr_process(r.handle, in, cast(u64) frames, null, output.data + start, cast(u64) room, *odone);
        output.count = start + cast(int) odone * r.channels;
        if c_error return soxr_error("process", c_error);
        frames = 0;
        if cast(int) odone < room break;
    }
    return "";
}

// Ends the input, and returns the next part of what soxr still holds, written to `output`. Call it until it returns
// nothing. After this, [process] fails until [reset].
flush :: (r: *Soxr_Resampler, output: [] $O) -> written: [] O, error: string
#modify {
    return is_sample_type(O), "soxr.flush: samples must be float32, float64, s32 or s16";
}

{
    error := check_call(r, r.input_type, data_type_of(O), 0, "flush", ending = true);
    if error return .[], error;
    if output.count % r.channels return .[], tprint("soxr.flush: an output of % samples doesn't divide into % channels", output.count, r.channels);
    r.ended = true;
    if !output.count return .[], "";
    odone: u64;
    c_error := C.soxr_process(r.handle, null, 0, null, output.data, cast(u64) (output.count / r.channels), *odone);
    if c_error return .[], soxr_error("flush", c_error);
    return array_view(output, 0, cast(int) odone * r.channels), "";
}

// Ends the input, and appends everything soxr still holds to `output`. After this, [process] fails until [reset].
flush :: (r: *Soxr_Resampler, output: *[..] $O) -> error: string
#modify {
    return is_sample_type(O), "soxr.flush: samples must be float32, float64, s32 or s16";
}

{
    error := check_call(r, r.input_type, data_type_of(O), 0, "flush", ending = true);
    if error return error;
    r.ended = true;
    ROOM :: 4096;
    while true {
        start := output.count;
        array_resize(output, start + ROOM * r.channels, initialize = false);
        odone: u64;
        c_error := C.soxr_process(r.handle, null, 0, null, output.data + start, ROOM, *odone);
        output.count = start + cast(int) odone * r.channels;
        if c_error return soxr_error("flush", c_error);
        if !odone break;
    }
    return "";
}

// Makes the resampler ready for a new stream with the same settings, as if just opened. A variable-rate one goes back
// to a ratio of 1.
reset :: (r: *Soxr_Resampler) -> error: string {
    if !r.handle return "soxr.reset: this Soxr_Resampler isn't open; get one from open_resampler";
    c_error := C.soxr_clear(r.handle);
    if c_error return soxr_error("reset", c_error);
    r.ended = false;
    if r.variable_rate {
        r.io_ratio = r.max_io_ratio;
        return set_io_ratio(r, 1);
    }
    return "";
}

// Changes the ratio of a variable-rate resampler, from [open_variable_resampler], to `io_ratio`: input frames taken
// per output frame. With `glide_frames` above 0, it moves there smoothly over that many output frames; otherwise at
// once. Fails on a resampler of fixed rate, or a ratio that isn't positive or is above the maximum it was opened with.
set_io_ratio :: (r: *Soxr_Resampler, io_ratio: float64, glide_frames := 0) -> error: string {
    if !r.handle return "soxr.set_io_ratio: this Soxr_Resampler isn't open; get one from open_variable_resampler";
    if !r.variable_rate return "soxr.set_io_ratio: this resampler has a fixed rate; open it with open_variable_resampler";
    if !(io_ratio > 0 && io_ratio <= r.max_io_ratio) return tprint("soxr.set_io_ratio: the ratio must be above 0 and at most %, not %", r.max_io_ratio, io_ratio);
    if glide_frames < 0 return tprint("soxr.set_io_ratio: glide_frames must be at least 0, not %", glide_frames);
    c_error := C.soxr_set_io_ratio(r.handle, io_ratio, cast(u64) glide_frames);
    if c_error return soxr_error("set_io_ratio", c_error);
    r.io_ratio = io_ratio;
    return "";
}

// How far the output lags the input so far, in output frames: what soxr holds that [flush] would give. 0 on a zero
// value.
delay :: (r: Soxr_Resampler) -> frames: float64 {
    if !r.handle return 0;
    return C.soxr_delay(r.handle);
} @UseResult

// How many output samples have been clipped to fit an integer output type since opening. 0 on a zero value.
clips :: (r: Soxr_Resampler) -> int {
    if !r.handle return 0;
    return cast(int) C.soxr_num_clips(r.handle).*;
} @UseResult

// The name of the engine soxr chose, such as "cr32s" (32-bit, SIMD), "cr64" (64-bit) or "vr32" (variable rate). Static;
// "" on a zero value.
engine :: (r: Soxr_Resampler) -> string {
    if !r.handle return "";
    return to_string(C.soxr_engine(r.handle));
} @UseResult

#scope_file

is_sample_type :: (T: Type) -> bool {
    return T == float32 || T == float64 || T == s32 || T == s16;
}

data_type_of :: ($T: Type) -> Soxr_Data_Type {
    #if T == float32 return .FLOAT32;
    else #if T == float64 return .FLOAT64;
    else #if T == s32 return .INT32;
    else return .INT16;
}

type_name :: (type: Soxr_Data_Type) -> string {
    if type == {
        case .FLOAT32; return "float32";
        case .FLOAT64; return "float64";
        case .INT32; return "s32";
        case .INT16; return "s16";
    }
    return tprint("Soxr_Data_Type %", cast(int) type);
}

check_rates :: (input_rate: float64, output_rate: float64, procedure: string) -> error: string {
    good :: (rate: float64) -> bool {
        return rate > 0 && rate < FLOAT64_INFINITY;
    }
    if !good(input_rate) return tprint("soxr.%: the input rate must be positive and finite, not %", procedure, input_rate);
    if !good(output_rate) return tprint("soxr.%: the output rate must be positive and finite, not %", procedure, output_rate);
    return "";
}

create :: (input_rate: float64, output_rate: float64, channels: int, options: Soxr_Options, variable_rate: bool, procedure: string) -> Soxr_Resampler, error: string {
    if channels < 1 || channels > 1 << 16 return .{}, tprint("soxr.%: channels must be from 1 to 65536, not %", procedure, channels);
    if !(options.quality >= .QUICK && options.quality <= .BITS_32) return .{}, tprint("soxr.%: unknown quality %", procedure, cast(int) options.quality);
    if !(options.phase >= .LINEAR && options.phase <= .MINIMUM) return .{}, tprint("soxr.%: unknown phase %", procedure, cast(int) options.phase);
    if !(options.input_type <= .INT16) return .{}, tprint("soxr.%: unknown input type %", procedure, cast(int) options.input_type);
    if !(options.output_type <= .INT16) return .{}, tprint("soxr.%: unknown output type %", procedure, cast(int) options.output_type);
    if !(options.gain >= 0 && options.gain < FLOAT64_INFINITY) return .{}, tprint("soxr.%: gain must be finite and at least 0, not %", procedure, options.gain);

    PHASE_BITS :: u8.[0x00, 0x10, 0x30];
    recipe := (cast(C.C_Ulong) options.quality) | PHASE_BITS[options.phase];
    if options.steep recipe |= C.SOXR_STEEP_FILTER;
    quality := C.soxr_quality_spec_(recipe, ifx variable_rate then cast(C.C_Ulong) C.SOXR_VR else 0);

    io := C.soxr_io_spec_(cast(C.soxr_datatype_t) options.input_type, cast(C.soxr_datatype_t) options.output_type);
    io.scale = options.gain;
    if !options.dither io.flags |= C.SOXR_NO_DITHER;

    runtime := C.soxr_runtime_spec_(1);

    c_error: C.soxr_error_t;
    handle := C.soxr_create(input_rate, output_rate, cast(u32) channels, *c_error, *io, *quality, *runtime);
    if c_error {
        if handle C.soxr_delete(handle);
        return .{}, soxr_error(procedure, c_error);
    }
    if !handle return .{}, tprint("soxr.%: soxr made no resampler", procedure);

    r: Soxr_Resampler;
    r.handle = handle;
    r.channels = channels;
    r.input_type = options.input_type;
    r.output_type = options.output_type;
    r.io_ratio = input_rate / output_rate;
    r.max_io_ratio = r.io_ratio;
    r.variable_rate = variable_rate;
    return r, "";
}

check_call :: (r: *Soxr_Resampler, input: Soxr_Data_Type, output: Soxr_Data_Type, input_count: int, procedure: string, ending := false) -> error: string {
    if !r.handle return tprint("soxr.%: this Soxr_Resampler isn't open; get one from open_resampler", procedure);
    if r.ended && !ending return tprint("soxr.%: the input has ended with flush; call reset to start again", procedure);
    if !ending && input != r.input_type return tprint("soxr.%: the resampler takes %, not %", procedure, type_name(r.input_type), type_name(input));
    if output != r.output_type return tprint("soxr.%: the resampler gives %, not %", procedure, type_name(r.output_type), type_name(output));
    if input_count % r.channels return tprint("soxr.%: % samples don't divide into % channels", procedure, input_count, r.channels);
    return "";
}

soxr_error :: (procedure: string, c_error: *u8) -> string {
    return tprint("soxr.%: %", procedure, to_string(c_error));
}

replace_prefix :: (text: string, old: string, new: string) -> string {
    if !begins_with(text, old) return text;
    return tprint("%1%2", new, slice(text, old.count, text.count - old.count));
}
