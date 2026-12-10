// RNNoise: noise suppression for speech, by a small recurrent neural network. It takes mono audio at 48 kHz, in frames
// of 480 samples (10 ms), and returns each frame with the noise turned down, plus the probability that the frame holds
// a voice. A [Rnnoise_Denoiser] runs it on a stream in blocks of any size, and [rnnoise] on a whole buffer.
//
// ```jai
// noisy: [48000] float32; // one second at 48 kHz, in [-1, 1]
// for *noisy it.* = (it_index % 109) / 218.0 - 0.25 + 0.05 * ((it_index * 7919 % 101) / 50.0 - 1);
// clean, error := rnnoise(noisy);
// defer array_free(clean);
// assert(error == "" && clean.count == noisy.count);
// ```
//
// Samples here are ordinary floats in [-1, 1]. RNNoise's own C API takes floats scaled as 16-bit integers, -32768 to
// 32767; this module scales by 32768 on the way in and out, which is exact, so results are bit for bit what the C API
// gives.
//
// Memory: RNNoise allocates each denoiser's state and each model's header with `malloc`, not `context.allocator`, and
// frees them in [close]; whatever this module hands you comes from `context.allocator`.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "rnnoise/c";`, which is the module this one
// uses, so `d.handle` passes straight to it.

#import "Basic";
#import "Math";
#import "File";
#import "String";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// The RNNoise release this wraps. Its model is the one that release ships, model version 0b50c45.
RNNOISE_VERSION :: "0.2";

// The only sample rate RNNoise works at. Resample other audio first: examples/resample.jai does it with bindings/soxr.
RNNOISE_SAMPLE_RATE :: 48000;

// Samples in one frame: 10 ms at 48 kHz. [denoise_frame] takes exactly this many.
RNNOISE_FRAME_SIZE :: 480;

// How many samples [denoise_frame]'s output lags its input: two frames. RNNoise works on overlapping windows of two
// frames, and since 0.2 it also looks one frame ahead before applying its gains, so a frame's output is the input of
// two frames before. (Upstream's rnnoise_demo drops one frame, a habit from 0.1, so its output is still one frame late.)
RNNOISE_FRAME_DELAY :: 2 * RNNOISE_FRAME_SIZE;

// How many samples the output of [denoise] (the streaming form) lags its input: [RNNOISE_FRAME_DELAY] plus one frame
// of buffering, which is what lets it take blocks of any size. 30 ms, whatever the block sizes.
RNNOISE_STREAM_LATENCY :: RNNOISE_FRAME_DELAY + RNNOISE_FRAME_SIZE;

// Which code path RNNoise's network runs on this CPU: "avx2", "sse4.1" or "sse2" on x64, picked by CPUID when the
// library first makes a denoiser; "neon" on arm64. Static text. The paths round differently, so output is identical
// only between machines on the same path.
//
// ```jai
// assert(array_find(string.["avx2", "sse4.1", "sse2", "neon"], rnnoise_simd()));
// ```
rnnoise_simd :: () -> string {
    return to_string(C.rnnoise_jai_simd());
} @UseResult

// A set of weights for RNNoise's network, loaded from a weights blob: the format upstream's `dump_weights_blob` writes,
// and what [rnnoise_default_model_blob] gives. Pass it to [open_rnnoise]. Release it with [close], after closing every
// denoiser made with it, since they read its weights in place.
//
// The blob must be for RNNoise 0.2's network shape (upstream's regular and "little" models both are) and in this
// machine's byte order.
Rnnoise_Model :: struct {
    handle: *C.RNNModel;
    blob: [] u8; // A copy of the blob, from the allocator it was made with.
    allocator: Allocator;
}

// Loads a model from a weights blob in memory, which is copied, so `blob` may go once this returns. Fails, with a
// reason, on anything that isn't a complete blob for this network. The copy comes from `context.allocator`.
make_rnnoise_model :: (blob: [] u8) -> Rnnoise_Model, error: string {
    if blob.count < 64 return .{}, tprint("rnnoise.make_rnnoise_model: % bytes is too short for a weights blob", blob.count);
    if blob.count > S32_MAX return .{}, tprint("rnnoise.make_rnnoise_model: % bytes is too big for RNNoise", blob.count);
    if !begins_with(cast(string) blob, "DNNw") return .{}, "rnnoise.make_rnnoise_model: not a weights blob: it doesn't start with \"DNNw\"";
    model: Rnnoise_Model;
    model.allocator = context.allocator;
    // RNNoise reads floats and ints from the blob in place, so it must be aligned as malloc's memory is.
    model.blob.data = alloc(blob.count);
    model.blob.count = blob.count;
    memcpy(model.blob.data, blob.data, blob.count);
    model.handle = C.rnnoise_model_from_buffer(model.blob.data, cast(s32) blob.count);
    if !model.handle {
        close(*model);
        return .{}, "rnnoise.make_rnnoise_model: out of memory";
    }
    // RNNoise only parses a model when a denoiser is made with it: do that now, so a bad blob fails here.
    probe := C.rnnoise_create(model.handle);
    if !probe {
        close(*model);
        return .{}, "rnnoise.make_rnnoise_model: the blob doesn't hold every array RNNoise 0.2's network needs, at the sizes it needs";
    }
    C.rnnoise_destroy(probe);
    return model, "";
} @Opens

// Loads a model from a weights blob file, as [make_rnnoise_model] does. Fails if the file can't be read.
load_rnnoise_model :: (path: string) -> Rnnoise_Model, error: string {
    data, ok := read_entire_file(path,, temp);
    if !ok return .{}, tprint("rnnoise.load_rnnoise_model: can't read %", path);
    model, error := make_rnnoise_model(cast([] u8) data);
    if error return .{}, tprint("%: %", path, error);
    return model, "";
} @Opens

// Frees a model, and zeroes it. Safe twice, and on a zero or failed value. Close every denoiser using it first.
close :: (model: *Rnnoise_Model) {
    if model.handle C.rnnoise_model_free(model.handle);
    if model.blob.data {
        push_allocator(model.allocator);
        free(model.blob.data);
    }
    model.* = .{};
}

// The model built into the library, as a weights blob: what upstream's `dump_weights_blob` writes, byte for byte. A
// starting point for [make_rnnoise_model], or for a file to edit. From `context.allocator`; about 1.4 MB.
rnnoise_default_model_blob :: () -> [] u8 {
    size := C.rnnoise_jai_default_model(null, 0);
    blob := NewArray(size, u8, initialized = false);
    written := C.rnnoise_jai_default_model(blob.data, blob.count);
    assert(written == size);
    return blob;
} @UseResult

// One stream of mono 48 kHz audio being denoised. Make it with [open_rnnoise] and release it with [close]. Feed it whole
// frames with [denoise_frame], or blocks of any size with [denoise]; use one or the other on a given denoiser, or
// [reset] between them.
//
// It allocates nothing after [open_rnnoise], so both are safe on an audio thread. Don't share one between threads;
// separate ones may run on separate threads.
//
// ```jai
// d, error := open_rnnoise();
// defer close(*d);
// assert(error == "");
//
// silence: [RNNOISE_FRAME_SIZE] float32;
// out: [RNNOISE_FRAME_SIZE] float32;
// vad := denoise_frame(*d, out, silence);
// assert(vad < 0.1);
// for out assert(it == 0);
// ```
Rnnoise_Denoiser :: struct {
    handle: *C.DenoiseState;
    model: *Rnnoise_Model; // As given to open_rnnoise; null for the built-in one.

    vad: float; // The voice probability of the most recent frame, from 0 to 1.
    frames: int; // Frames processed since opened or reset.

    // The streaming form's buffers: input waiting for a whole frame, and the last frame's output, handed out as input
    // arrives.
    pending: int;
    input: [RNNOISE_FRAME_SIZE] float32;
    output: [RNNOISE_FRAME_SIZE] float32;
}

// Makes a denoiser, with the built-in model, or with `model`, which must then stay open until this denoiser is closed.
// Pair it with [close], which is safe even when this fails. Fails only when out of memory, or on a model that's closed.
open_rnnoise :: (model: *Rnnoise_Model = null) -> Rnnoise_Denoiser, error: string {
    if model && !model.handle return .{}, "rnnoise.open_rnnoise: this model isn't loaded; get one from load_rnnoise_model or make_rnnoise_model";
    d: Rnnoise_Denoiser;
    d.handle = C.rnnoise_create(ifx model then model.handle else null);
    if !d.handle return .{}, "rnnoise.open_rnnoise: RNNoise couldn't make a denoiser with this model";
    d.model = model;
    return d, "";
} @Opens

// Frees what a denoiser holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (d: *Rnnoise_Denoiser) {
    if d.handle C.rnnoise_destroy(d.handle);
    d.* = .{};
}

// Forgets all audio so far, as if just opened with the same model: the next frame starts a new stream.
reset :: (d: *Rnnoise_Denoiser) {
    assert(d.handle != null, "rnnoise.reset: this denoiser isn't open; get one from open_rnnoise");
    result := C.rnnoise_init(d.handle, ifx d.model then d.model.handle else null);
    assert(result == 0, "rnnoise.reset: RNNoise couldn't set the denoiser up again");
    model := d.model;
    handle := d.handle;
    d.* = .{ handle = handle, model = model };
}

// Denoises one frame: exactly [RNNOISE_FRAME_SIZE] samples in [-1, 1] at 48 kHz. Returns the probability, 0 to 1, that
// the frame holds a voice. The output lags the input by [RNNOISE_FRAME_DELAY] samples, so the first two frames out are
// silence, the second fading in. `out` may be `in`. Output may stray a little past [-1, 1].
denoise_frame :: (d: *Rnnoise_Denoiser, out: [] float32, in: [] float32) -> vad: float {
    assert(d.handle != null, "rnnoise.denoise_frame: this denoiser isn't open; get one from open_rnnoise");
    assert(in.count == RNNOISE_FRAME_SIZE && out.count == RNNOISE_FRAME_SIZE, "rnnoise.denoise_frame: a frame is % samples; got % in and % out", RNNOISE_FRAME_SIZE, in.count, out.count);
    scaled: [RNNOISE_FRAME_SIZE] float32 = ---;
    for in scaled[it_index] = it * 32768;
    vad := C.rnnoise_process_frame(d.handle, scaled.data, scaled.data);
    for scaled out[it_index] = it * (1.0 / 32768);
    d.vad = vad;
    d.frames += 1;
    return vad;
}

// Denoises one frame of 16-bit samples, converting the result back as upstream's rnnoise_demo does: toward zero, so
// the output is bit for bit what rnnoise_demo writes. Values past the 16-bit range, which rnnoise_demo leaves
// undefined, are clamped. Otherwise as the float form.
denoise_frame :: (d: *Rnnoise_Denoiser, out: [] s16, in: [] s16) -> vad: float {
    assert(d.handle != null, "rnnoise.denoise_frame: this denoiser isn't open; get one from open_rnnoise");
    assert(in.count == RNNOISE_FRAME_SIZE && out.count == RNNOISE_FRAME_SIZE, "rnnoise.denoise_frame: a frame is % samples; got % in and % out", RNNOISE_FRAME_SIZE, in.count, out.count);
    scaled: [RNNOISE_FRAME_SIZE] float32 = ---;
    for in scaled[it_index] = cast(float32) it;
    vad := C.rnnoise_process_frame(d.handle, scaled.data, scaled.data);
    for scaled {
        clamped := clamp(it, -32768.0, 32767.0);
        out[it_index] = cast(s16) clamped; // truncates toward zero, as C does
    }
    d.vad = vad;
    d.frames += 1;
    return vad;
}

// Denoises a block of any size, the streaming form: `out` gets `in.count` samples, lagging `in` by
// [RNNOISE_STREAM_LATENCY] samples, so the first that many are silence. `out` may be `in`, and must be as long. Frames
// are processed as they fill; `d.vad` is then the latest frame's voice probability, and `d.frames` counts them.
// Input must be 48 kHz.
//
// ```jai
// d, error := open_rnnoise();
// defer close(*d);
// assert(error == "");
// block: [100] float32; // any size, even one that doesn't divide a frame
// for 1..20 denoise(*d, block, block);
// assert(d.frames == 2000 / RNNOISE_FRAME_SIZE);
// ```
denoise :: (d: *Rnnoise_Denoiser, out: [] float32, in: [] float32) {
    assert(d.handle != null, "rnnoise.denoise: this denoiser isn't open; get one from open_rnnoise");
    assert(out.count == in.count, "rnnoise.denoise: out has % samples and in has %; they must match", out.count, in.count);
    for i: 0..in.count - 1 {
        x := in[i];
        out[i] = d.output[d.pending];
        d.input[d.pending] = x;
        d.pending += 1;
        if d.pending == RNNOISE_FRAME_SIZE {
            denoise_frame(d, d.output, d.input);
            d.pending = 0;
        }
    }
}

// Denoises a whole buffer of mono 48 kHz audio in [-1, 1], in one call. The result is as long as `samples` and lined up
// with it: the delay is taken out, and the last partial frame is completed with silence. Uses the built-in model, or
// `model`. Fails as [open_rnnoise] does. The result comes from `context.allocator`.
rnnoise :: (samples: [] float32, model: *Rnnoise_Model = null) -> denoised: [] float32, error: string {
    d, error := open_rnnoise(model);
    defer close(*d);
    if error return .{}, error;
    result := NewArray(samples.count, float32, initialized = false);
    frame: [RNNOISE_FRAME_SIZE] float32 = ---;
    out: [RNNOISE_FRAME_SIZE] float32;
    // Frame k's output is frame k - 2's input, so two more frames than the input holds, then drop the first two.
    LAG :: RNNOISE_FRAME_DELAY / RNNOISE_FRAME_SIZE;
    frames := (samples.count + RNNOISE_FRAME_SIZE - 1) / RNNOISE_FRAME_SIZE;
    for k: 0..frames + LAG - 1 {
        start := k * RNNOISE_FRAME_SIZE;
        for i: 0..RNNOISE_FRAME_SIZE - 1 frame[i] = ifx start + i < samples.count then samples[start + i] else 0;
        denoise_frame(*d, out, frame);
        if k < LAG continue;
        to := start - RNNOISE_FRAME_DELAY;
        for i: 0..min(RNNOISE_FRAME_SIZE, samples.count - to) - 1 result[to + i] = out[i];
    }
    return result, "";
} @UseResult
