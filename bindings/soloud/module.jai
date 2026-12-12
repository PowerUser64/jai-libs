// SoLoud: an audio engine with playback, offline rendering, speech and retro synthesis, filters, buses and 3D audio.
//
// Offline, with the null driver, nothing needs an audio device:
//
// ```jai
// engine: Soloud;
// error := init(*engine, .NULL_DRIVER);
// defer close(*engine);
// assert(error.kind == .NONE, error.message);
//
// speech, speech_error := make_soloud_speech("Hello from Jai");
// defer close(*speech);
// assert(speech_error.kind == .NONE, speech_error.message);
//
// voice := play(engine, speech, volume = 0.8);
// set_pan(voice, -0.5);
//
// samples := render_until_finished(engine, max_seconds = 30);
// defer array_free(samples);
// assert(samples.count > 0 && !is_valid(voice));
// ```
//
// For a real device, use `init(*engine)` or [init_or_null] and let the voice play.
//
// Memory: SoLoud allocates its engine, sources and filters with `new`, not `context.allocator`, and [close] frees them;
// what this module returns for you to keep, [render] and [render_until_finished], comes from `context.allocator`, so
// `,, temp` works on them.
//
// Every engine, source, filter and voice group is a small handle, released once with `close(*x)`, which zeroes it. That's
// safe twice on the same variable, and on a zero or failed value. A copy of a handle is another name for the same object,
// and is left holding a stale pointer when the original is closed: close only one of them.
//
// Using a zero or closed handle asserts with a message, or returns a [Soloud_Error] from procedures that can fail, and
// never reaches C. A zero [Voice] is fine: it's what you get when nothing started.
//
// A source may be closed after its engine, so `defer` order doesn't matter. Once its engine is gone, though, [close] is
// the only thing you can do with a source that played on it. A [Voice] or [Voice_Group] mustn't be used at all after its
// engine is closed, as it points at that engine and nothing can tell it has gone.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "soloud/c";`, which is the module this one
// uses, with upstream's names, so `engine.ptr` passes straight to it.

#import "Basic";
#import "Math";

#load "raw.jai";

// ---- Errors -------------------------------------------------------------------------------------------------------

// What went wrong. `.NONE` is zero, so `if error.kind` means it failed.
Soloud_Error_Kind :: enum u8 {
    NONE :: 0;
    INVALID_PARAMETER :: 1;
    FILE_NOT_FOUND :: 2;
    FILE_LOAD_FAILED :: 3;
    DLL_NOT_FOUND :: 4;
    OUT_OF_MEMORY :: 5;
    NOT_IMPLEMENTED :: 6;
    UNKNOWN_ERROR :: 7;
}

// What procedures that can fail return, last. `message` is SoLoud's own static text, or for a mistake this module caught
// itself, temporary text saying which call and why. Nothing here needs freeing.
Soloud_Error :: struct {
    kind: Soloud_Error_Kind;
    code: s32; // SoLoud's own number.
    message: string;
}

// One line in temporary storage: "no error", or "FILE_NOT_FOUND: File not found".
//
// ```jai
// assert(error_text(.{}) == "no error");
// wav, error := load_wav("/no/such/file.wav");
// defer close(*wav);
// assert(error_text(error) == "FILE_NOT_FOUND: File not found");
// ```
error_text :: (error: Soloud_Error) -> string {
    if !error.kind return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// The static text SoLoud has for a kind of error.
error_string :: (kind: Soloud_Error_Kind) -> string {
    // getErrorString is an instance method that uses no state. Loaders can fail before any engine exists.
    temporary := C.Soloud_create();
    defer C.Soloud_destroy(temporary);
    return to_string(C.Soloud_getErrorString(temporary, cast(s32) kind));
} @UseResult

// ---- Engine -------------------------------------------------------------------------------------------------------

// Where the sound goes. See [init] for what this build has.
Soloud_Backend :: enum u32 {
    AUTO :: 0;
    SDL1 :: 1;
    SDL2 :: 2;
    PORTAUDIO :: 3;
    WINMM :: 4;
    XAUDIO2 :: 5;
    WASAPI :: 6;
    ALSA :: 7;
    JACK :: 8;
    OSS :: 9;
    OPENAL :: 10;
    COREAUDIO :: 11;
    OPENSLES :: 12;
    VITA_HOMEBREW :: 13;
    MINIAUDIO :: 14;
    NOSOUND :: 15;
    NULL_DRIVER :: 16;
}

// Options for [init]. `.CLIP_ROUNDOFF` is SoLoud's soft clipper; without it, clipping is hard.
Soloud_Flags :: enum_flags u32 {
    CLIP_ROUNDOFF :: 1;
    ENABLE_VISUALIZATION :: 2;
    LEFT_HANDED_3D :: 4;
    NO_FPU_REGISTER_CHANGE :: 8;
}

// How samples are resampled when rates differ.
Soloud_Resampler :: enum u32 {
    POINT :: 0;
    LINEAR :: 1;
    CATMULLROM :: 2;
}

// The audio engine. Declare one and call [init], then pass it by value; release it with [close].
Soloud :: struct {
    ptr: *void;
}

// Starts an engine, closing what was in `engine` first. Pair it with [close], which is safe even when this fails. Which
// backends this build has:
//   Linux    .MINIAUDIO (.AUTO; loads ALSA, PulseAudio or JACK at run time) and .NULL_DRIVER
//   macOS    .COREAUDIO (.AUTO) and .NULL_DRIVER
//   Windows  .WASAPI (.AUTO), .WINMM and .NULL_DRIVER
//
// .NULL_DRIVER makes no sound and needs no device: nothing is mixed unless you call [mix] yourself. It also keeps SoLoud
// from turning on flush-to-zero in your thread's FPU flags, as it otherwise would on the first mix, since here that
// thread is yours and not a private audio thread.
//
// Zero for `sample_rate` or `buffer_size` means the default: 44100 and 2048. Only one engine at a time can use a real
// device, because upstream's backends keep global state. Null-driver engines are independent.
init :: (engine: *Soloud, backend := Soloud_Backend.AUTO, flags := Soloud_Flags.CLIP_ROUNDOFF, sample_rate := 0, buffer_size := 0, channels := 2) -> Soloud_Error {
    close(engine);
    if sample_rate < 0 || sample_rate > U32_MAX return invalid(tprint("soloud.init: sample rate % is out of range", sample_rate));
    if buffer_size < 0 || buffer_size > U32_MAX return invalid(tprint("soloud.init: buffer size % is out of range", buffer_size));
    final_flags := flags;
    if backend == .NULL_DRIVER final_flags |= .NO_FPU_REGISTER_CHANGE;
    engine.ptr = C.Soloud_create();
    C.soloud_shim_engine_created(engine.ptr);
    result := check(C.Soloud_initEx(engine.ptr, cast(u32) final_flags, cast(u32) backend, cast(u32) sample_rate, cast(u32) buffer_size, to_u32(channels)));
    if result.kind close(engine);
    return result;
}

// Tries a real device, then falls back to the null driver. `is_null` tells you which you got. The error is set only if
// the null driver failed too, which takes invalid arguments. Pair it with [close].
init_or_null :: (engine: *Soloud, flags := Soloud_Flags.CLIP_ROUNDOFF, sample_rate := 0, buffer_size := 0, channels := 2) -> is_null: bool, Soloud_Error {
    error := init(engine, .AUTO, flags, sample_rate, buffer_size, channels);
    if !error.kind return false, error;
    error = init(engine, .NULL_DRIVER, flags, sample_rate, buffer_size, channels);
    return true, error;
}

// Stops everything, frees the engine and zeroes it. Safe twice, and on a zero or failed value. Close voice groups before
// this; sources and filters may go in either order, as long as no voice still uses a filter.
close :: (engine: *Soloud) {
    if engine.ptr {
        C.soloud_shim_engine_destroyed(engine.ptr);
        C.Soloud_deinit(engine.ptr);
        C.Soloud_destroy(engine.ptr);
    }
    engine.* = .{};
}

// Which backend is running.
backend_id :: (engine: Soloud) -> Soloud_Backend {
    if !engine_open(engine, "backend_id") return .AUTO;
    return cast(Soloud_Backend) C.Soloud_getBackendId(engine.ptr);
} @UseResult

// The running backend's name, such as "null driver". Static.
backend_name :: (engine: Soloud) -> string {
    if !engine_open(engine, "backend_name") return "";
    return to_string(C.Soloud_getBackendString(engine.ptr));
} @UseResult

// How many channels the engine mixes to.
backend_channels :: (engine: Soloud) -> int {
    if !engine_open(engine, "backend_channels") return 0;
    return C.Soloud_getBackendChannels(engine.ptr);
} @UseResult

// The engine's sample rate, in Hz.
backend_sample_rate :: (engine: Soloud) -> int {
    if !engine_open(engine, "backend_sample_rate") return 0;
    return C.Soloud_getBackendSamplerate(engine.ptr);
} @UseResult

// How many frames SoLoud mixes at a time.
backend_buffer_size :: (engine: Soloud) -> int {
    if !engine_open(engine, "backend_buffer_size") return 0;
    return C.Soloud_getBackendBufferSize(engine.ptr);
} @UseResult

// SoLoud's version number, such as 202002.
//
// ```jai
// assert(soloud_version() == 202002);
// ```
soloud_version :: () -> int {
    // An instance method that uses no state, as for error_string.
    temporary := C.Soloud_create();
    defer C.Soloud_destroy(temporary);
    return C.Soloud_getVersion(temporary);
} @UseResult

// Sets the volume of the whole mix.
set_global_volume :: (engine: Soloud, volume: float32) {
    if engine_open(engine, "set_global_volume") C.Soloud_setGlobalVolume(engine.ptr, volume);
}

// The volume of the whole mix.
get_global_volume :: (engine: Soloud) -> float32 {
    if !engine_open(engine, "get_global_volume") return 0;
    return C.Soloud_getGlobalVolume(engine.ptr);
} @UseResult

// Fades the whole mix to a volume.
fade_global_volume :: (engine: Soloud, to: float32, seconds: float64) {
    if engine_open(engine, "fade_global_volume") C.Soloud_fadeGlobalVolume(engine.ptr, to, seconds);
}

// Swings the whole mix between two volumes, once every `seconds`.
oscillate_global_volume :: (engine: Soloud, from: float32, to: float32, seconds: float64) {
    if engine_open(engine, "oscillate_global_volume") C.Soloud_oscillateGlobalVolume(engine.ptr, from, to, seconds);
}

// Sets the scaler after clipping, 0.95 by default. Set it to 1 to keep levels exact.
set_post_clip_scaler :: (engine: Soloud, scaler: float32) {
    if engine_open(engine, "set_post_clip_scaler") C.Soloud_setPostClipScaler(engine.ptr, scaler);
}

// The scaler after clipping.
get_post_clip_scaler :: (engine: Soloud) -> float32 {
    if !engine_open(engine, "get_post_clip_scaler") return 0;
    return C.Soloud_getPostClipScaler(engine.ptr);
} @UseResult

// Sets the resampler for the final mix.
set_main_resampler :: (engine: Soloud, resampler: Soloud_Resampler) {
    if engine_open(engine, "set_main_resampler") C.Soloud_setMainResampler(engine.ptr, cast(u32) resampler);
}

// The resampler for the final mix.
get_main_resampler :: (engine: Soloud) -> Soloud_Resampler {
    if !engine_open(engine, "get_main_resampler") return .POINT;
    return cast(Soloud_Resampler) C.Soloud_getMainResampler(engine.ptr);
} @UseResult

// Stops every voice.
stop_all :: (engine: Soloud) {
    if engine_open(engine, "stop_all") C.Soloud_stopAll(engine.ptr);
}

// Pauses or resumes every voice.
pause_all :: (engine: Soloud, paused := true) {
    if engine_open(engine, "pause_all") C.Soloud_setPauseAll(engine.ptr, cast(s32) paused);
}

// How many voices exist, audible or not.
voice_count :: (engine: Soloud) -> int {
    if !engine_open(engine, "voice_count") return 0;
    return C.Soloud_getVoiceCount(engine.ptr);
} @UseResult

// How many voices are being mixed right now.
active_voice_count :: (engine: Soloud) -> int {
    if !engine_open(engine, "active_voice_count") return 0;
    return C.Soloud_getActiveVoiceCount(engine.ptr);
} @UseResult

// How many voices may be mixed at once.
max_active_voice_count :: (engine: Soloud) -> int {
    if !engine_open(engine, "max_active_voice_count") return 0;
    return C.Soloud_getMaxActiveVoiceCount(engine.ptr);
} @UseResult

// Sets how many voices may be mixed at once. SoLoud refuses more than it has room for.
set_max_active_voice_count :: (engine: Soloud, count: int) -> Soloud_Error {
    if !engine.ptr return not_open("set_max_active_voice_count", "engine");
    return check(C.Soloud_setMaxActiveVoiceCount(engine.ptr, to_u32(count)));
}

// How many voices are playing this source.
count_voices :: (engine: Soloud, source: Audio_Source) -> int {
    if !engine_open(engine, "count_voices") || !source_open(source, "count_voices") return 0;
    return C.Soloud_countAudioSource(engine.ptr, source.ptr);
} @UseResult

// Sets where a speaker is, for 3D audio. Fails on a channel the engine doesn't have.
set_speaker_position :: (engine: Soloud, channel: int, position: Vector3) -> Soloud_Error {
    if !engine.ptr return not_open("set_speaker_position", "engine");
    return check(C.Soloud_setSpeakerPosition(engine.ptr, to_u32(channel), position.x, position.y, position.z));
}

// Where a speaker is. Fails on a channel the engine doesn't have.
get_speaker_position :: (engine: Soloud, channel: int) -> Vector3, Soloud_Error {
    if !engine.ptr return .{}, not_open("get_speaker_position", "engine");
    p: Vector3;
    error := check(C.Soloud_getSpeakerPosition(engine.ptr, to_u32(channel), *p.x, *p.y, *p.z));
    return p, error;
}

// Turns on the data for [calc_fft], [wave_data] and [approximate_volume], as the `.ENABLE_VISUALIZATION` flag does.
set_visualization :: (engine: Soloud, enabled := true) {
    if engine_open(engine, "set_visualization") C.Soloud_setVisualizationEnable(engine.ptr, cast(s32) enabled);
}

// The spectrum of the last mix, 256 values. Borrowed: it's SoLoud's, and holds until the next mix.
calc_fft :: (engine: Soloud) -> [] float32 {
    if !engine_open(engine, "calc_fft") return .[];
    return view_256(C.Soloud_calcFFT(engine.ptr));
} @UseResult

// The waveform of the last mix, 256 values. Borrowed: it's SoLoud's, and holds until the next mix.
wave_data :: (engine: Soloud) -> [] float32 {
    if !engine_open(engine, "wave_data") return .[];
    return view_256(C.Soloud_getWave(engine.ptr));
} @UseResult

// How loud one channel of the last mix was. 0 on a channel the engine doesn't have.
approximate_volume :: (engine: Soloud, channel: int) -> float32 {
    if !engine_open(engine, "approximate_volume") return 0;
    return C.Soloud_getApproximateVolume(engine.ptr, to_u32(channel));
} @UseResult

// ---- Rendering ----------------------------------------------------------------------------------------------------

// Fills `buffer` with interleaved float32 frames, `backend_channels` per frame, and moves the engine's clock forward by
// that much audio. Any length works: it's mixed in blocks SoLoud's scratch space can take. Returns the number of frames;
// values left over after the last whole frame are set to zero.
//
// This is for the .NULL_DRIVER. A real backend's own thread is mixing as well, and the two would share the clock.
//
// ```jai
// engine: Soloud;
// init(*engine, .NULL_DRIVER, channels = 2);
// defer close(*engine);
// buffer: [101] float32;
// assert(mix(engine, buffer) == 50 && buffer[100] == 0);
// ```
mix :: (engine: Soloud, buffer: [] float32) -> frames: int {
    if !engine_open(engine, "mix") return 0;
    channels := backend_channels(engine);
    block := backend_buffer_size(engine);
    frames := buffer.count / channels;
    done := 0;
    while done < frames {
        n := min(frames - done, block);
        C.Soloud_mix(engine.ptr, buffer.data + done * channels, cast(u32) n);
        done += n;
    }
    for frames * channels..buffer.count - 1 buffer[it] = 0;
    return frames;
}

// The same with interleaved 16-bit output.
mix :: (engine: Soloud, buffer: [] s16) -> frames: int {
    if !engine_open(engine, "mix") return 0;
    channels := backend_channels(engine);
    block := backend_buffer_size(engine);
    frames := buffer.count / channels;
    done := 0;
    while done < frames {
        n := min(frames - done, block);
        C.Soloud_mixSigned16(engine.ptr, buffer.data + done * channels, cast(u32) n);
        done += n;
    }
    for frames * channels..buffer.count - 1 buffer[it] = 0;
    return frames;
}

// Mixes the given time into a new interleaved buffer, from `context.allocator`: release it with `array_free`. No time, or
// less, gives an empty buffer.
//
// ```jai
// engine: Soloud;
// init(*engine, .NULL_DRIVER, sample_rate = 48000, channels = 2);
// defer close(*engine);
// samples := render(engine, 0.5);
// defer array_free(samples);
// assert(samples.count == 48000);
// ```
render :: (engine: Soloud, seconds: float64) -> [] float32 {
    if !engine_open(engine, "render") return .[];
    if !(seconds == seconds && seconds > 0) return .[];
    frames := cast(int) (seconds * cast(float64) backend_sample_rate(engine) + 0.5);
    buffer := NewArray(frames * backend_channels(engine), float32, false);
    mix(engine, buffer);
    return buffer;
} @UseResult

// Mixes until no voice is left, or until `max_seconds` have been rendered, into a new interleaved buffer from
// `context.allocator`: release it with `array_free`. A looping or paused voice never finishes, so it gets you `max_seconds`
// of audio.
render_until_finished :: (engine: Soloud, max_seconds: float64) -> [] float32 {
    if !engine_open(engine, "render_until_finished") return .[];
    if !(max_seconds == max_seconds && max_seconds > 0) return .[];
    channels := backend_channels(engine);
    block := backend_buffer_size(engine);
    limit := cast(int) (max_seconds * cast(float64) backend_sample_rate(engine) + 0.5);
    out: [..] float32;
    done := 0;
    while done < limit && voice_count(engine) > 0 {
        n := min(block, limit - done);
        array_resize(*out, (done + n) * channels, initialize = false);
        C.Soloud_mix(engine.ptr, out.data + done * channels, cast(u32) n);
        done += n;
    }
    result: [] float32;
    result.data = out.data;
    result.count = out.count;
    return result;
} @UseResult

// ---- Audio sources ------------------------------------------------------------------------------------------------

// What every kind of source shares. Soloud_Wav, Soloud_Speech, Soloud_Bus and the rest convert to this implicitly, and
// a pointer to one converts to `*Audio_Source`, so the procedures here take any of them.
//
// Sources are small handles: copying one doesn't copy the sound. Release each once with [close].
Audio_Source :: struct {
    ptr: *void;
}

// A sound decoded into memory, from WAV, FLAC, MP3 or Ogg Vorbis.
Soloud_Wav :: struct {
    #as using source: Audio_Source;
}

// A sound decoded while it plays.
Soloud_Wav_Stream :: struct {
    #as using source: Audio_Source;
}

// A formant speech synthesizer for English text.
Soloud_Speech :: struct {
    #as using source: Audio_Source;
}

// A retro sound effect.
Sfxr :: struct {
    #as using source: Audio_Source;
}

// A noise generator.
Soloud_Noise :: struct {
    #as using source: Audio_Source;
}

// A MONOTONE tracker song.
Monotone :: struct {
    #as using source: Audio_Source;
}

// A register dump for the SID or TED chips.
Ted_Sid :: struct {
    #as using source: Audio_Source;
}

// The VIC-20's sound chip.
Vic :: struct {
    #as using source: Audio_Source;
}

// A formant synthesizer for Finnish text.
Vizsn :: struct {
    #as using source: Audio_Source;
}

// A mixer that is itself a source.
Soloud_Bus :: struct {
    #as using source: Audio_Source;
}

// Plays sources one after the other, without a gap.
Soloud_Queue :: struct {
    #as using source: Audio_Source;
}

// How a 3D source gets quieter with distance `d`, which is first kept between the minimum and the maximum:
//
//     INVERSE      min / (min + rolloff (d - min))
//     LINEAR       1 - rolloff (d - min) / (max - min)
//     EXPONENTIAL  (d / min) ^ -rolloff
//
// The minimum must be above zero, and for LINEAR the maximum must be above the minimum. Otherwise the gain can be 0 / 0,
// and what comes out is as loud as it can be.
Attenuation_Model :: enum u32 {
    NONE :: 0;
    INVERSE :: 1;
    LINEAR :: 2;
    EXPONENTIAL :: 3;
}

// These all go through one type's C entry point. The C API has a copy of each per type, and every copy calls the same
// AudioSource member after a pointer cast, or a virtual one that dispatches on the object. The sources are all
// single-inheritance from AudioSource, so the cast changes nothing: the C API's own `Soloud_play` relies on that too.

// Stops the source's voices, if its engine still exists, frees it and zeroes it. Safe twice, and on a zero or failed
// value. It takes any kind of source.
//
// ```jai
// wav := make_soloud_wav();
// close(*wav);
// assert(wav.ptr == null);
// close(*wav);
//
// speech: Soloud_Speech;
// close(*speech);
// ```
close :: (source: *Audio_Source) {
    if source.ptr C.soloud_shim_source_destroy(source.ptr);
    source.* = .{};
}

// Sets the volume new voices of this source start at.
set_volume :: (source: Audio_Source, volume: float32) {
    if source_open(source, "set_volume") C.Wav_setVolume(source.ptr, volume);
}

// Sets whether new voices of this source loop.
set_looping :: (source: Audio_Source, looping := true) {
    if source_open(source, "set_looping") C.Wav_setLooping(source.ptr, cast(s32) looping);
}

// Sets whether new voices stop when this source is closed.
set_auto_stop :: (source: Audio_Source, auto_stop := true) {
    if source_open(source, "set_auto_stop") C.Wav_setAutoStop(source.ptr, cast(s32) auto_stop);
}

// Sets where a looping voice goes back to.
set_loop_point :: (source: Audio_Source, seconds: float64) {
    if source_open(source, "set_loop_point") C.Wav_setLoopPoint(source.ptr, seconds);
}

// Where a looping voice goes back to.
get_loop_point :: (source: Audio_Source) -> seconds: float64 {
    if !source_open(source, "get_loop_point") return 0;
    return C.Wav_getLoopPoint(source.ptr);
} @UseResult

// Sets what new voices do while inaudible: keep their place (`must_tick`), or end (`kill`).
set_inaudible_behavior :: (source: Audio_Source, must_tick: bool, kill: bool) {
    if source_open(source, "set_inaudible_behavior") C.Wav_setInaudibleBehavior(source.ptr, cast(s32) must_tick, cast(s32) kill);
}

// Sets the distances between which new 3D voices fade.
set_3d_min_max_distance :: (source: Audio_Source, min_distance: float32, max_distance: float32) {
    if source_open(source, "set_3d_min_max_distance") C.Wav_set3dMinMaxDistance(source.ptr, min_distance, max_distance);
}

// Sets how new 3D voices fade with distance.
set_3d_attenuation :: (source: Audio_Source, model: Attenuation_Model, rolloff: float32) {
    if source_open(source, "set_3d_attenuation") C.Wav_set3dAttenuation(source.ptr, cast(u32) model, rolloff);
}

// Scales the Doppler effect on new 3D voices: 0 is none, and below zero it's the wrong way around.
set_3d_doppler_factor :: (source: Audio_Source, factor: float32) {
    if source_open(source, "set_3d_doppler_factor") C.Wav_set3dDopplerFactor(source.ptr, factor);
}

// Sets whether new 3D voices are placed relative to the listener.
set_3d_listener_relative :: (source: Audio_Source, relative := true) {
    if source_open(source, "set_3d_listener_relative") C.Wav_set3dListenerRelative(source.ptr, cast(s32) relative);
}

// Sets whether distance delays the start of new 3D voices.
set_3d_distance_delay :: (source: Audio_Source, delay := true) {
    if source_open(source, "set_3d_distance_delay") C.Wav_set3dDistanceDelay(source.ptr, cast(s32) delay);
}

// Stops every voice playing this source. Its engine must still exist.
stop :: (source: Audio_Source) {
    if source_open(source, "stop") C.Wav_stop(source.ptr);
}

// Puts a filter in one of the source's slots, 0 to 7, for voices started after this. The filter must outlive them. To
// empty a slot, use [clear_filter].
set_filter :: (source: Audio_Source, slot: int, filter: Soloud_Filter) {
    if source_open(source, "set_filter") && filter_open(filter, "set_filter") C.Wav_setFilter(source.ptr, to_u32(slot), filter.ptr);
}

// Empties one of the source's filter slots.
clear_filter :: (source: Audio_Source, slot: int) {
    if source_open(source, "clear_filter") C.Wav_setFilter(source.ptr, to_u32(slot), null);
}

// ---- Soloud_Wav: fully decoded in memory --------------------------------------------------------------------------

// Makes an empty [Soloud_Wav], to fill with [load] or [set_samples]. Release it with [close].
make_soloud_wav :: () -> Soloud_Wav {
    return .{ source = .{ ptr = C.Wav_create() } };
} @Opens

// Decodes a file into a new [Soloud_Wav]. Release it with [close], even on failure.
load_wav :: (path: string) -> Soloud_Wav, Soloud_Error {
    wav := make_soloud_wav();
    error := load(wav, path);
    return wav, error;
} @Opens

// From the bytes of an encoded file. They're decoded right away, so `data` needn't stay around.
load_wav :: (data: [] u8) -> Soloud_Wav, Soloud_Error {
    wav := make_soloud_wav();
    error := load(wav, data);
    return wav, error;
} @Opens

// From raw samples, which are copied. Multi-channel samples are not interleaved: all of channel 0, then all of channel 1.
// Release it with [close], even on failure.
//
// ```jai
// samples: [100] float32;
// wav, error := wav_from_samples(samples, sample_rate = 100);
// defer close(*wav);
// assert(error.kind == .NONE && length(wav) == 1);
//
// bad, bad_error := wav_from_samples(samples, channels = 0);
// defer close(*bad);
// assert(bad_error.kind == .INVALID_PARAMETER);
// ```
wav_from_samples :: (samples: [] float32, sample_rate := 44100, channels := 1) -> Soloud_Wav, Soloud_Error {
    wav := make_soloud_wav();
    error := set_samples(wav, samples, sample_rate, channels);
    return wav, error;
} @Opens

// From signed 16-bit samples, which are converted.
wav_from_samples :: (samples: [] s16, sample_rate := 44100, channels := 1) -> Soloud_Wav, Soloud_Error {
    wav := make_soloud_wav();
    error := set_samples(wav, samples, sample_rate, channels);
    return wav, error;
} @Opens

// From unsigned 8-bit samples, which are converted: 128 is silence.
wav_from_samples :: (samples: [] u8, sample_rate := 44100, channels := 1) -> Soloud_Wav, Soloud_Error {
    wav := make_soloud_wav();
    error := set_samples(wav, samples, sample_rate, channels);
    return wav, error;
} @Opens

// Decodes a file into this [Soloud_Wav], replacing what it held.
load :: (wav: Soloud_Wav, path: string) -> Soloud_Error {
    if !wav.ptr return not_open("load", "Soloud_Wav");
    return check(C.Wav_load(wav.ptr, temp_c_string(path)));
}

// From the bytes of an encoded file. They're decoded right away, so `data` needn't stay around.
load :: (wav: Soloud_Wav, data: [] u8) -> Soloud_Error {
    if !wav.ptr return not_open("load", "Soloud_Wav");
    if !fits(data.count) return too_long("load", data.count);
    return check(C.Wav_loadMemEx(wav.ptr, data.data, cast(u32) data.count, 0, 0));
}

// Replaces what this [Soloud_Wav] holds with a copy of raw samples, laid out as for [wav_from_samples]. `sample_rate` must
// be positive, and `channels` from 1 to 8.
set_samples :: (wav: Soloud_Wav, samples: [] float32, sample_rate := 44100, channels := 1) -> Soloud_Error {
    error := check_raw_samples(wav, samples.count, sample_rate, channels);
    if error.kind return error;
    return check(C.Wav_loadRawWaveEx(wav.ptr, samples.data, cast(u32) samples.count, cast(float32) sample_rate, cast(u32) channels, 1, 0));
}

// From signed 16-bit samples, which are converted.
set_samples :: (wav: Soloud_Wav, samples: [] s16, sample_rate := 44100, channels := 1) -> Soloud_Error {
    error := check_raw_samples(wav, samples.count, sample_rate, channels);
    if error.kind return error;
    return check(C.Wav_loadRawWave16Ex(wav.ptr, samples.data, cast(u32) samples.count, cast(float32) sample_rate, cast(u32) channels));
}

// From unsigned 8-bit samples, which are converted: 128 is silence.
set_samples :: (wav: Soloud_Wav, samples: [] u8, sample_rate := 44100, channels := 1) -> Soloud_Error {
    error := check_raw_samples(wav, samples.count, sample_rate, channels);
    if error.kind return error;
    return check(C.Wav_loadRawWave8Ex(wav.ptr, samples.data, cast(u32) samples.count, cast(float32) sample_rate, cast(u32) channels));
}

// How long the sound lasts.
length :: (wav: Soloud_Wav) -> seconds: float64 {
    if !source_open(wav, "length") return 0;
    return C.Wav_getLength(wav.ptr);
} @UseResult

// ---- Soloud_Wav_Stream: decoded while playing ---------------------------------------------------------------------

// Makes an empty [Soloud_Wav_Stream], to fill with [load]. Release it with [close].
make_soloud_wav_stream :: () -> Soloud_Wav_Stream {
    return .{ source = .{ ptr = C.WavStream_create() } };
} @Opens

// Opens a file to be decoded as it plays. Release it with [close], even on failure.
load_wav_stream :: (path: string) -> Soloud_Wav_Stream, Soloud_Error {
    stream := make_soloud_wav_stream();
    error := load(stream, path);
    return stream, error;
} @Opens

// From the bytes of an encoded file. They're copied, because they are read for as long as the stream plays.
load_wav_stream :: (data: [] u8) -> Soloud_Wav_Stream, Soloud_Error {
    stream := make_soloud_wav_stream();
    error := load(stream, data);
    return stream, error;
} @Opens

// Opens a file to be decoded as this stream plays.
load :: (stream: Soloud_Wav_Stream, path: string) -> Soloud_Error {
    if !stream.ptr return not_open("load", "Soloud_Wav_Stream");
    return check(C.WavStream_load(stream.ptr, temp_c_string(path)));
}

// From the bytes of an encoded file. They're copied, because they are read for as long as the stream plays.
load :: (stream: Soloud_Wav_Stream, data: [] u8) -> Soloud_Error {
    if !stream.ptr return not_open("load", "Soloud_Wav_Stream");
    if !fits(data.count) return too_long("load", data.count);
    return check(C.WavStream_loadMemEx(stream.ptr, data.data, cast(u32) data.count, 1, 1));
}

// Reads the whole file into memory first, so it isn't read from disk during playback.
load_to_memory :: (stream: Soloud_Wav_Stream, path: string) -> Soloud_Error {
    if !stream.ptr return not_open("load_to_memory", "Soloud_Wav_Stream");
    return check(C.WavStream_loadToMem(stream.ptr, temp_c_string(path)));
}

// How long the sound lasts.
length :: (stream: Soloud_Wav_Stream) -> seconds: float64 {
    if !source_open(stream, "length") return 0;
    return C.WavStream_getLength(stream.ptr);
} @UseResult

// ---- Speech -------------------------------------------------------------------------------------------------------

// The waveform a [Soloud_Speech] voice is built from.
Speech_Waveform :: enum s32 {
    SAW :: 0;
    TRIANGLE :: 1;
    SIN :: 2;
    SQUARE :: 3;
    PULSE :: 4;
    NOISE :: 5;
    WARBLE :: 6;
}

// Makes a speech synthesizer for English text. It's unmistakably a robot. Release it with [close], even on failure.
make_soloud_speech :: (text := "") -> Soloud_Speech, Soloud_Error {
    speech := Soloud_Speech.{ source = .{ ptr = C.Speech_create() } };
    error: Soloud_Error;
    if text error = set_text(speech, text);
    return speech, error;
} @Opens

// Sets what it says. The text is copied.
set_text :: (speech: Soloud_Speech, text: string) -> Soloud_Error {
    if !speech.ptr return not_open("set_text", "Soloud_Speech");
    return check(C.Speech_setText(speech.ptr, temp_c_string(text)));
}

// Sets how it sounds.
set_params :: (speech: Soloud_Speech, base_frequency := 1330, base_speed: float32 = 10, base_declination: float32 = 0.5, waveform := Speech_Waveform.TRIANGLE) -> Soloud_Error {
    if !speech.ptr return not_open("set_params", "Soloud_Speech");
    return check(C.Speech_setParamsEx(speech.ptr, to_u32(base_frequency), base_speed, base_declination, cast(s32) waveform));
}

// ---- Sfxr ---------------------------------------------------------------------------------------------------------

// A kind of sound effect for [make_sfxr].
Sfxr_Preset :: enum s32 {
    COIN :: 0;
    LASER :: 1;
    EXPLOSION :: 2;
    POWERUP :: 3;
    HURT :: 4;
    JUMP :: 5;
    BLIP :: 6;
}

// Makes a retro sound effect. The seed picks a variation, and the same seed gives the same sound. Release it with
// [close], even on failure.
make_sfxr :: (preset: Sfxr_Preset, seed := 0) -> Sfxr, Soloud_Error {
    sfxr := Sfxr.{ source = .{ ptr = C.Sfxr_create() } };
    error := load_preset(sfxr, preset, seed);
    return sfxr, error;
} @Opens

// Replaces the sound with a preset.
load_preset :: (sfxr: Sfxr, preset: Sfxr_Preset, seed := 0) -> Soloud_Error {
    if !sfxr.ptr return not_open("load_preset", "Sfxr");
    return check(C.Sfxr_loadPreset(sfxr.ptr, cast(s32) preset, cast,trunc(s32) seed));
}

// Replaces the sound with a parameter file saved by the sfxr tool.
load_params :: (sfxr: Sfxr, path: string) -> Soloud_Error {
    if !sfxr.ptr return not_open("load_params", "Sfxr");
    return check(C.Sfxr_loadParams(sfxr.ptr, temp_c_string(path)));
}

// From the bytes of such a file.
load_params :: (sfxr: Sfxr, data: [] u8) -> Soloud_Error {
    if !sfxr.ptr return not_open("load_params", "Sfxr");
    if !fits(data.count) return too_long("load_params", data.count);
    return check(C.Sfxr_loadParamsMemEx(sfxr.ptr, data.data, cast(u32) data.count, 0, 0));
}

// Sets every parameter back to its default.
reset_params :: (sfxr: Sfxr) {
    if source_open(sfxr, "reset_params") C.Sfxr_resetParams(sfxr.ptr);
}

// ---- Noise, Monotone, TedSid, Vic, Vizsn --------------------------------------------------------------------------

// The spectrum of a [Soloud_Noise].
Noise_Type :: enum s32 {
    WHITE :: 0;
    PINK :: 1;
    BROWNISH :: 2;
    BLUEISH :: 3;
}

// Makes a noise generator. Release it with [close].
make_soloud_noise :: (type := Noise_Type.WHITE) -> Soloud_Noise {
    noise := Soloud_Noise.{ source = .{ ptr = C.Noise_create() } };
    set_type(noise, type);
    return noise;
} @Opens

// Sets the spectrum.
set_type :: (noise: Soloud_Noise, type: Noise_Type) {
    if source_open(noise, "set_type") C.Noise_setType(noise.ptr, cast(s32) type);
}

// Sets the level of each of ten octaves.
set_octave_scale :: (noise: Soloud_Noise, octaves: [10] float32) {
    o := octaves;
    if source_open(noise, "set_octave_scale") C.Noise_setOctaveScale(noise.ptr, o[0], o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9]);
}

// The shape of a wave in [Monotone] and [make_robotize_filter].
Wave_Shape :: enum s32 {
    SQUARE :: 0;
    SAW :: 1;
    SIN :: 2;
    TRIANGLE :: 3;
    BOUNCE :: 4;
    JAWS :: 5;
    HUMPS :: 6;
    FSQUARE :: 7;
    FSAW :: 8;
}

// Makes an empty [Monotone], to fill with [load]. Release it with [close].
make_monotone :: () -> Monotone {
    return .{ source = .{ ptr = C.Monotone_create() } };
} @Opens

// Loads a song from a file.
load :: (song: Monotone, path: string) -> Soloud_Error {
    if !song.ptr return not_open("load", "Monotone");
    return check(C.Monotone_load(song.ptr, temp_c_string(path)));
}

// Loads a song from the bytes of a file.
load :: (song: Monotone, data: [] u8) -> Soloud_Error {
    if !song.ptr return not_open("load", "Monotone");
    if !fits(data.count) return too_long("load", data.count);
    return check(C.Monotone_loadMemEx(song.ptr, data.data, cast(u32) data.count, 0, 0));
}

// Sets how many channels of sound it has, and their waveform.
set_params :: (song: Monotone, hardware_channels: int, waveform := Wave_Shape.SQUARE) -> Soloud_Error {
    if !song.ptr return not_open("set_params", "Monotone");
    return check(C.Monotone_setParamsEx(song.ptr, to_s32(hardware_channels), cast(s32) waveform));
}

// Makes an empty [Ted_Sid], to fill with [load]. Release it with [close].
make_ted_sid :: () -> Ted_Sid {
    return .{ source = .{ ptr = C.TedSid_create() } };
} @Opens

// Loads a register dump from a file.
load :: (song: Ted_Sid, path: string) -> Soloud_Error {
    if !song.ptr return not_open("load", "Ted_Sid");
    return check(C.TedSid_load(song.ptr, temp_c_string(path)));
}

// Loads a register dump from the bytes of a file.
load :: (song: Ted_Sid, data: [] u8) -> Soloud_Error {
    if !song.ptr return not_open("load", "Ted_Sid");
    if !fits(data.count) return too_long("load", data.count);
    return check(C.TedSid_loadMemEx(song.ptr, data.data, cast(u32) data.count, 0, 0));
}

// Which television standard's clock a [Vic] runs at.
Vic_Model :: enum s32 {
    PAL :: 0;
    NTSC :: 1;
}

// The four register numbers of the VIC-20's sound chip.
Vic_Register :: enum s32 {
    BASS :: 0;
    ALTO :: 1;
    SOPRANO :: 2;
    NOISE :: 3;
}

// Makes a [Vic]. Release it with [close].
make_vic :: () -> Vic {
    return .{ source = .{ ptr = C.Vic_create() } };
} @Opens

// Sets the television standard.
set_model :: (vic: Vic, model: Vic_Model) {
    if source_open(vic, "set_model") C.Vic_setModel(vic.ptr, cast(s32) model);
}

// The television standard.
get_model :: (vic: Vic) -> Vic_Model {
    if !source_open(vic, "get_model") return .PAL;
    return cast(Vic_Model) C.Vic_getModel(vic.ptr);
} @UseResult

// Writes a sound register.
set_register :: (vic: Vic, register: Vic_Register, value: u8) {
    if source_open(vic, "set_register") C.Vic_setRegister(vic.ptr, cast(s32) register, value);
}

// Reads a sound register.
get_register :: (vic: Vic, register: Vic_Register) -> u8 {
    if !source_open(vic, "get_register") return 0;
    return C.Vic_getRegister(vic.ptr, cast(s32) register);
} @UseResult

// Makes a synthesizer for Finnish text. Release it with [close].
make_vizsn :: (text := "") -> Vizsn {
    vizsn := Vizsn.{ source = .{ ptr = C.Vizsn_create() } };
    if text set_text(vizsn, text);
    return vizsn;
} @Opens

// Sets what it says. The text is copied.
set_text :: (vizsn: Vizsn, text: string) {
    if source_open(vizsn, "set_text") C.Vizsn_setText(vizsn.ptr, temp_c_string(text));
}

// ---- Soloud_Bus and Soloud_Queue ----------------------------------------------------------------------------------

// Makes a bus. Start it with `play(engine, bus)`, then play sounds on it, and the bus's voice scales them all. Until the
// bus is playing, a sound played on it gets the zero [Voice]. Release it with [close], even on failure.
//
// ```jai
// engine: Soloud;
// init(*engine, .NULL_DRIVER);
// defer close(*engine);
// samples: [1000] float32;
// wav := wav_from_samples(samples);
// defer close(*wav);
//
// bus := make_soloud_bus();
// defer close(*bus);
// assert(!is_valid(play(bus, wav)));
//
// bus_voice := play(engine, bus);
// voice := play(bus, wav);
// assert(is_valid(voice));
// set_volume(bus_voice, 0.5);
// ```
make_soloud_bus :: (channels := 2) -> Soloud_Bus, Soloud_Error {
    bus := Soloud_Bus.{ source = .{ ptr = C.Bus_create() } };
    error := set_channels(bus, channels);
    return bus, error;
} @Opens

// Sets how many channels the bus mixes to.
set_channels :: (bus: Soloud_Bus, channels: int) -> Soloud_Error {
    if !bus.ptr return not_open("set_channels", "Soloud_Bus");
    return check(C.Bus_setChannels(bus.ptr, to_u32(channels)));
}

// Turns on the data for [calc_fft], [wave_data] and [approximate_volume] on this bus.
set_visualization :: (bus: Soloud_Bus, enabled := true) {
    if source_open(bus, "set_visualization") C.Bus_setVisualizationEnable(bus.ptr, cast(s32) enabled);
}

// The spectrum of the bus's last mix, 256 values. Borrowed: it's SoLoud's, and holds until the next mix.
calc_fft :: (bus: Soloud_Bus) -> [] float32 {
    if !source_open(bus, "calc_fft") return .[];
    return view_256(C.Bus_calcFFT(bus.ptr));
} @UseResult

// The waveform of the bus's last mix, 256 values. Borrowed: it's SoLoud's, and holds until the next mix.
wave_data :: (bus: Soloud_Bus) -> [] float32 {
    if !source_open(bus, "wave_data") return .[];
    return view_256(C.Bus_getWave(bus.ptr));
} @UseResult

// How loud one channel of the bus's last mix was.
approximate_volume :: (bus: Soloud_Bus, channel: int) -> float32 {
    if !source_open(bus, "approximate_volume") return 0;
    return C.Bus_getApproximateVolume(bus.ptr, to_u32(channel));
} @UseResult

// How many voices on this bus are being mixed.
active_voice_count :: (bus: Soloud_Bus) -> int {
    if !source_open(bus, "active_voice_count") return 0;
    return C.Bus_getActiveVoiceCount(bus.ptr);
} @UseResult

// Sets the bus's resampler.
set_resampler :: (bus: Soloud_Bus, resampler: Soloud_Resampler) {
    if source_open(bus, "set_resampler") C.Bus_setResampler(bus.ptr, cast(u32) resampler);
}

// The bus's resampler.
get_resampler :: (bus: Soloud_Bus) -> Soloud_Resampler {
    if !source_open(bus, "get_resampler") return .POINT;
    return cast(Soloud_Resampler) C.Bus_getResampler(bus.ptr);
} @UseResult

// Plays a source on this bus. A negative volume means the source's own volume.
play :: (bus: Soloud_Bus, source: Audio_Source, volume: float32 = -1, pan: float32 = 0, paused := false) -> Voice {
    if !source_open(bus, "play") || !source_open(source, "play") return .{};
    handle := C.Bus_playEx(bus.ptr, source.ptr, volume, pan, cast(s32) paused);
    return .{ C.soloud_shim_source_engine(bus.ptr), handle };
}

// Plays a source on this bus at a precise time on your own clock.
play_clocked :: (bus: Soloud_Bus, sound_time: float64, source: Audio_Source, volume: float32 = -1, pan: float32 = 0) -> Voice {
    if !source_open(bus, "play_clocked") || !source_open(source, "play_clocked") return .{};
    handle := C.Bus_playClockedEx(bus.ptr, sound_time, source.ptr, volume, pan);
    return .{ C.soloud_shim_source_engine(bus.ptr), handle };
}

// Plays a source in 3D on this bus.
play_3d :: (bus: Soloud_Bus, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1, paused := false) -> Voice {
    if !source_open(bus, "play_3d") || !source_open(source, "play_3d") return .{};
    p, v := position, velocity;
    handle := C.Bus_play3dEx(bus.ptr, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, cast(s32) paused);
    return .{ C.soloud_shim_source_engine(bus.ptr), handle };
}

// Plays a source in 3D on this bus at a precise time on your own clock.
play_3d_clocked :: (bus: Soloud_Bus, sound_time: float64, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1) -> Voice {
    if !source_open(bus, "play_3d_clocked") || !source_open(source, "play_3d_clocked") return .{};
    p, v := position, velocity;
    handle := C.Bus_play3dClockedEx(bus.ptr, sound_time, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume);
    return .{ C.soloud_shim_source_engine(bus.ptr), handle };
}

// Moves a voice that is already playing onto this bus.
annex :: (bus: Soloud_Bus, voice: Voice) {
    if source_open(bus, "annex") C.Bus_annexSound(bus.ptr, voice.handle);
}

// Makes a queue. Set the format, start it with `play(engine, queue)`, then add to it with [play]. Release it with
// [close], even on failure.
make_soloud_queue :: (sample_rate := 44100, channels := 2) -> Soloud_Queue, Soloud_Error {
    queue := Soloud_Queue.{ source = .{ ptr = C.Queue_create() } };
    if sample_rate <= 0 return queue, invalid(tprint("soloud.make_soloud_queue: sample rate must be positive, not %", sample_rate));
    error := check(C.Queue_setParamsEx(queue.ptr, cast(float32) sample_rate, to_u32(channels)));
    return queue, error;
} @Opens

// Adds a source to the end of a queue that is playing. It must match the queue's format; [set_params_from] makes sure it
// does.
play :: (queue: Soloud_Queue, source: Audio_Source) -> Soloud_Error {
    if !queue.ptr return not_open("play", "Soloud_Queue");
    if !source.ptr return not_open("play", "source");
    return check(C.Queue_play(queue.ptr, source.ptr));
}

// Sets the queue's format to a source's.
set_params_from :: (queue: Soloud_Queue, source: Audio_Source) -> Soloud_Error {
    if !queue.ptr return not_open("set_params_from", "Soloud_Queue");
    if !source.ptr return not_open("set_params_from", "source");
    return check(C.Queue_setParamsFromAudioSource(queue.ptr, source.ptr));
}

// How many sources are waiting, counting the one playing.
queue_count :: (queue: Soloud_Queue) -> int {
    if !source_open(queue, "queue_count") return 0;
    return C.Queue_getQueueCount(queue.ptr);
} @UseResult

// Whether this source is the one playing now.
is_playing :: (queue: Soloud_Queue, source: Audio_Source) -> bool {
    if !source_open(queue, "is_playing") || !source_open(source, "is_playing") return false;
    return C.Queue_isCurrentlyPlaying(queue.ptr, source.ptr) != 0;
} @UseResult

// ---- Playing ------------------------------------------------------------------------------------------------------

// One playing instance of a source. Everything here is safe once the voice has ended, or on the zero Voice, where it
// does nothing and getters return zero. It isn't safe once the engine is closed. There's nothing to release.
Voice :: struct {
    engine: *void;
    handle: u32;
}

// Starts a source playing. A negative volume means the source's own volume.
//
// ```jai
// engine: Soloud;
// init(*engine, .NULL_DRIVER);
// defer close(*engine);
// samples: [1000] float32;
// wav := wav_from_samples(samples);
// defer close(*wav);
// voice := play(engine, wav, volume = 0.5, pan = -1);
// assert(is_valid(voice) && get_volume(voice) == 0.5);
// stop(voice);
// assert(!is_valid(voice) && get_volume(voice) == 0);
// ```
play :: (engine: Soloud, source: Audio_Source, volume: float32 = -1, pan: float32 = 0, paused := false) -> Voice {
    if !engine_open(engine, "play") || !source_open(source, "play") return .{};
    return .{ engine.ptr, C.Soloud_playEx(engine.ptr, source.ptr, volume, pan, cast(s32) paused, 0) };
}

// Starts at a precise time on your own clock, for sounds fired from a game loop that must not jitter.
play_clocked :: (engine: Soloud, sound_time: float64, source: Audio_Source, volume: float32 = -1, pan: float32 = 0) -> Voice {
    if !engine_open(engine, "play_clocked") || !source_open(source, "play_clocked") return .{};
    return .{ engine.ptr, C.Soloud_playClockedEx(engine.ptr, sound_time, source.ptr, volume, pan, 0) };
}

// Plays at full volume in all speakers, with no panning or 3D, and protected from being dropped.
play_background :: (engine: Soloud, source: Audio_Source, volume: float32 = -1, paused := false) -> Voice {
    if !engine_open(engine, "play_background") || !source_open(source, "play_background") return .{};
    return .{ engine.ptr, C.Soloud_playBackgroundEx(engine.ptr, source.ptr, volume, cast(s32) paused, 0) };
}

// Starts a source in 3D. Call [update_3d_audio] to apply it.
play_3d :: (engine: Soloud, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1, paused := false) -> Voice {
    if !engine_open(engine, "play_3d") || !source_open(source, "play_3d") return .{};
    p, v := position, velocity;
    return .{ engine.ptr, C.Soloud_play3dEx(engine.ptr, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, cast(s32) paused, 0) };
}

// Starts a source in 3D at a precise time on your own clock.
play_3d_clocked :: (engine: Soloud, sound_time: float64, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1) -> Voice {
    if !engine_open(engine, "play_3d_clocked") || !source_open(source, "play_3d_clocked") return .{};
    p, v := position, velocity;
    return .{ engine.ptr, C.Soloud_play3dClockedEx(engine.ptr, sound_time, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, 0) };
}

// Whether the voice is still playing or paused. False for the zero Voice.
is_valid :: (voice: Voice) -> bool {
    return voice.engine != null && C.Soloud_isValidVoiceHandle(voice.engine, voice.handle) != 0;
} @UseResult

// Stops the voice. It's silent from the next mix on.
stop :: (voice: Voice) {
    if voice.engine C.Soloud_stop(voice.engine, voice.handle);
}

// Moves to a time in the sound. Fails on a source that can't seek, or on the zero Voice.
seek :: (voice: Voice, seconds: float64) -> Soloud_Error {
    if !voice.engine return invalid("soloud.seek: this is the zero Voice");
    return check(C.Soloud_seek(voice.engine, voice.handle, seconds));
}

// Sets the voice's volume.
set_volume :: (voice: Voice, volume: float32) {
    if voice.engine C.Soloud_setVolume(voice.engine, voice.handle, volume);
}

// The voice's volume.
get_volume :: (voice: Voice) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getVolume(voice.engine, voice.handle);
} @UseResult

// The volume with the global volume, 3D and faders taken into account.
overall_volume :: (voice: Voice) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getOverallVolume(voice.engine, voice.handle);
} @UseResult

// Sets the pan: -1 is left, 1 is right, with a constant-power law: at 0 each side gets cos(45 degrees).
set_pan :: (voice: Voice, pan: float32) {
    if voice.engine C.Soloud_setPan(voice.engine, voice.handle, pan);
}

// The pan, from -1 to 1.
get_pan :: (voice: Voice) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getPan(voice.engine, voice.handle);
} @UseResult

// Sets the gain of each side directly.
set_pan_absolute :: (voice: Voice, left: float32, right: float32) {
    if voice.engine C.Soloud_setPanAbsolute(voice.engine, voice.handle, left, right);
}

// Sets the gain of one output channel.
set_channel_volume :: (voice: Voice, channel: int, volume: float32) {
    if voice.engine C.Soloud_setChannelVolume(voice.engine, voice.handle, to_u32(channel), volume);
}

// Sets the speed: 1 is normal, 2 is twice as fast and an octave up. Fails on zero or less, or on the zero Voice.
set_relative_play_speed :: (voice: Voice, speed: float32) -> Soloud_Error {
    if !voice.engine return invalid("soloud.set_relative_play_speed: this is the zero Voice");
    return check(C.Soloud_setRelativePlaySpeed(voice.engine, voice.handle, speed));
}

// The speed, where 1 is normal.
get_relative_play_speed :: (voice: Voice) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getRelativePlaySpeed(voice.engine, voice.handle);
} @UseResult

// Sets the sample rate the sound plays at.
set_sample_rate :: (voice: Voice, sample_rate: float32) {
    if voice.engine C.Soloud_setSamplerate(voice.engine, voice.handle, sample_rate);
}

// The sample rate the sound plays at.
get_sample_rate :: (voice: Voice) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getSamplerate(voice.engine, voice.handle);
} @UseResult

// Pauses or resumes the voice.
set_pause :: (voice: Voice, paused := true) {
    if voice.engine C.Soloud_setPause(voice.engine, voice.handle, cast(s32) paused);
}

// Whether the voice is paused.
get_pause :: (voice: Voice) -> bool {
    if !voice.engine return false;
    return C.Soloud_getPause(voice.engine, voice.handle) != 0;
} @UseResult

// Sets whether the voice is protected from being dropped when too many are playing.
set_protect :: (voice: Voice, protect := true) {
    if voice.engine C.Soloud_setProtectVoice(voice.engine, voice.handle, cast(s32) protect);
}

// Whether the voice is protected.
get_protect :: (voice: Voice) -> bool {
    if !voice.engine return false;
    return C.Soloud_getProtectVoice(voice.engine, voice.handle) != 0;
} @UseResult

// Sets whether the voice loops.
set_looping :: (voice: Voice, looping := true) {
    if voice.engine C.Soloud_setLooping(voice.engine, voice.handle, cast(s32) looping);
}

// Whether the voice loops.
get_looping :: (voice: Voice) -> bool {
    if !voice.engine return false;
    return C.Soloud_getLooping(voice.engine, voice.handle) != 0;
} @UseResult

// Sets whether the voice stops when its source is closed.
set_auto_stop :: (voice: Voice, auto_stop := true) {
    if voice.engine C.Soloud_setAutoStop(voice.engine, voice.handle, cast(s32) auto_stop);
}

// Whether the voice stops when its source is closed.
get_auto_stop :: (voice: Voice) -> bool {
    if !voice.engine return false;
    return C.Soloud_getAutoStop(voice.engine, voice.handle) != 0;
} @UseResult

// Sets where the looping voice goes back to.
set_loop_point :: (voice: Voice, seconds: float64) {
    if voice.engine C.Soloud_setLoopPoint(voice.engine, voice.handle, seconds);
}

// Where the looping voice goes back to.
get_loop_point :: (voice: Voice) -> seconds: float64 {
    if !voice.engine return 0;
    return C.Soloud_getLoopPoint(voice.engine, voice.handle);
} @UseResult

// How many times the voice has looped.
loop_count :: (voice: Voice) -> int {
    if !voice.engine return 0;
    return C.Soloud_getLoopCount(voice.engine, voice.handle);
} @UseResult

// Sets what the voice does while inaudible: keep its place (`must_tick`), or end (`kill`).
set_inaudible_behavior :: (voice: Voice, must_tick: bool, kill: bool) {
    if voice.engine C.Soloud_setInaudibleBehavior(voice.engine, voice.handle, cast(s32) must_tick, cast(s32) kill);
}

// Sets the silence before the voice starts, in samples. Negative counts as none.
set_delay_samples :: (voice: Voice, samples: int) {
    if voice.engine C.Soloud_setDelaySamples(voice.engine, voice.handle, cast(u32) clamp(samples, 0, U32_MAX));
}

// How long the voice has played, in seconds, counting faster and slower play.
stream_time :: (voice: Voice) -> seconds: float64 {
    if !voice.engine return 0;
    return C.Soloud_getStreamTime(voice.engine, voice.handle);
} @UseResult

// Where in the sound the voice is, in seconds.
stream_position :: (voice: Voice) -> seconds: float64 {
    if !voice.engine return 0;
    return C.Soloud_getStreamPosition(voice.engine, voice.handle);
} @UseResult

// A value a source reports about itself, under a number that source defines.
info :: (voice: Voice, key: int) -> float32 {
    if !voice.engine return 0;
    return C.Soloud_getInfo(voice.engine, voice.handle, to_u32(key));
} @UseResult

// Fades the volume to a value.
fade_volume :: (voice: Voice, to: float32, seconds: float64) {
    if voice.engine C.Soloud_fadeVolume(voice.engine, voice.handle, to, seconds);
}

// Fades the pan to a value.
fade_pan :: (voice: Voice, to: float32, seconds: float64) {
    if voice.engine C.Soloud_fadePan(voice.engine, voice.handle, to, seconds);
}

// Fades the speed to a value.
fade_relative_play_speed :: (voice: Voice, to: float32, seconds: float64) {
    if voice.engine C.Soloud_fadeRelativePlaySpeed(voice.engine, voice.handle, to, seconds);
}

// Swings the volume between two values, once every `seconds`.
oscillate_volume :: (voice: Voice, from: float32, to: float32, seconds: float64) {
    if voice.engine C.Soloud_oscillateVolume(voice.engine, voice.handle, from, to, seconds);
}

// Swings the pan between two values, once every `seconds`.
oscillate_pan :: (voice: Voice, from: float32, to: float32, seconds: float64) {
    if voice.engine C.Soloud_oscillatePan(voice.engine, voice.handle, from, to, seconds);
}

// Swings the speed between two values, once every `seconds`.
oscillate_relative_play_speed :: (voice: Voice, from: float32, to: float32, seconds: float64) {
    if voice.engine C.Soloud_oscillateRelativePlaySpeed(voice.engine, voice.handle, from, to, seconds);
}

// Stops the voice after a time.
schedule_stop :: (voice: Voice, seconds: float64) {
    if voice.engine C.Soloud_scheduleStop(voice.engine, voice.handle, seconds);
}

// Pauses the voice after a time.
schedule_pause :: (voice: Voice, seconds: float64) {
    if voice.engine C.Soloud_schedulePause(voice.engine, voice.handle, seconds);
}

// ---- Voice groups -------------------------------------------------------------------------------------------------

// Several voices controlled as one: every Voice procedure takes a group too, and applies to all its members. A group
// remembers only voices that are still playing. Release it with [close], before its engine.
Voice_Group :: struct {
    #as using voice: Voice;
}

// Makes a group, or returns one with the zero handle if all groups are in use.
//
// ```jai
// engine: Soloud;
// init(*engine, .NULL_DRIVER);
// defer close(*engine);
// group := make_voice_group(engine);
// defer close(*group);
// assert(group.handle != 0 && is_empty(group));
// ```
make_voice_group :: (engine: Soloud) -> Voice_Group {
    if !engine_open(engine, "make_voice_group") return .{};
    return .{ voice = .{ engine.ptr, C.Soloud_createVoiceGroup(engine.ptr) } };
} @Opens

// Frees the group, leaving its voices playing, and zeroes it. Safe twice, and on a zero value. Its engine must still
// exist.
close :: (group: *Voice_Group) {
    if group.engine C.Soloud_destroyVoiceGroup(group.engine, group.handle);
    group.* = .{};
}

// Adds a voice to the group. Fails on a zero or closed group.
add :: (group: Voice_Group, voice: Voice) -> Soloud_Error {
    if !group.engine return not_open("add", "Voice_Group");
    return check(C.Soloud_addVoiceToGroup(group.engine, group.handle, voice.handle));
}

// Whether the group has no voices still playing. True for a zero group.
is_empty :: (group: Voice_Group) -> bool {
    if !group.engine return true;
    return C.Soloud_isVoiceGroupEmpty(group.engine, group.handle) != 0;
} @UseResult

// ---- 3D -----------------------------------------------------------------------------------------------------------

// The archive fixes two mistakes of SoLoud's here: the distance gain was applied twice, and Doppler was the wrong way
// around. The README says how, and how to get the old sound.

// Applies everything set by the procedures below. Call it once per update, not after each.
update_3d_audio :: (engine: Soloud) {
    if engine_open(engine, "update_3d_audio") C.Soloud_update3dAudio(engine.ptr);
}

// Sets the speed of sound, for Doppler and delay. Fails on zero or less.
set_3d_sound_speed :: (engine: Soloud, speed: float32) -> Soloud_Error {
    if !engine.ptr return not_open("set_3d_sound_speed", "engine");
    return check(C.Soloud_set3dSoundSpeed(engine.ptr, speed));
}

// The speed of sound.
get_3d_sound_speed :: (engine: Soloud) -> float32 {
    if !engine_open(engine, "get_3d_sound_speed") return 0;
    return C.Soloud_get3dSoundSpeed(engine.ptr);
} @UseResult

// Sets where the listener is, which way it faces, and how it's moving.
set_3d_listener :: (engine: Soloud, position: Vector3, at: Vector3, up: Vector3, velocity := Vector3.{}) {
    if !engine_open(engine, "set_3d_listener") return;
    p, a, u, v := position, at, up, velocity;
    C.Soloud_set3dListenerParametersEx(engine.ptr, p.x, p.y, p.z, a.x, a.y, a.z, u.x, u.y, u.z, v.x, v.y, v.z);
}

// Sets where the listener is.
set_3d_listener_position :: (engine: Soloud, p: Vector3) {
    if engine_open(engine, "set_3d_listener_position") C.Soloud_set3dListenerPosition(engine.ptr, p.x, p.y, p.z);
}

// Sets which way the listener faces.
set_3d_listener_at :: (engine: Soloud, p: Vector3) {
    if engine_open(engine, "set_3d_listener_at") C.Soloud_set3dListenerAt(engine.ptr, p.x, p.y, p.z);
}

// Sets which way is up for the listener.
set_3d_listener_up :: (engine: Soloud, p: Vector3) {
    if engine_open(engine, "set_3d_listener_up") C.Soloud_set3dListenerUp(engine.ptr, p.x, p.y, p.z);
}

// Sets how the listener is moving.
set_3d_listener_velocity :: (engine: Soloud, p: Vector3) {
    if engine_open(engine, "set_3d_listener_velocity") C.Soloud_set3dListenerVelocity(engine.ptr, p.x, p.y, p.z);
}

// Sets where a voice is and how it's moving.
set_3d_source :: (voice: Voice, position: Vector3, velocity := Vector3.{}) {
    if !voice.engine return;
    p, v := position, velocity;
    C.Soloud_set3dSourceParametersEx(voice.engine, voice.handle, p.x, p.y, p.z, v.x, v.y, v.z);
}

// Sets where a voice is.
set_3d_source_position :: (voice: Voice, p: Vector3) {
    if voice.engine C.Soloud_set3dSourcePosition(voice.engine, voice.handle, p.x, p.y, p.z);
}

// Sets how a voice is moving.
set_3d_source_velocity :: (voice: Voice, p: Vector3) {
    if voice.engine C.Soloud_set3dSourceVelocity(voice.engine, voice.handle, p.x, p.y, p.z);
}

// Sets the distances between which a voice fades.
set_3d_min_max_distance :: (voice: Voice, min_distance: float32, max_distance: float32) {
    if voice.engine C.Soloud_set3dSourceMinMaxDistance(voice.engine, voice.handle, min_distance, max_distance);
}

// Sets how a voice fades with distance.
set_3d_attenuation :: (voice: Voice, model: Attenuation_Model, rolloff: float32) {
    if voice.engine C.Soloud_set3dSourceAttenuation(voice.engine, voice.handle, cast(u32) model, rolloff);
}

// Scales the Doppler effect on a voice: 0 is none, and below zero it's the wrong way around.
set_3d_doppler_factor :: (voice: Voice, factor: float32) {
    if voice.engine C.Soloud_set3dSourceDopplerFactor(voice.engine, voice.handle, factor);
}

// ---- Filters ------------------------------------------------------------------------------------------------------

// What every filter shares, and a filter of any kind converts to it, as does a pointer to one. Filters are handles, like
// sources: release each once with [close], after the voices using it.
Soloud_Filter :: struct {
    ptr: *void;
}

// A resonant lowpass, highpass or bandpass.
Biquad_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Repeats what goes through it.
Echo_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Lowers the sample rate and bit depth.
Lofi_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// A flanger.
Flanger_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// A reverb.
Freeverb_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Boosts the bass.
Bassboost_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Makes it sound like a robot.
Robotize_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Distorts the waveform.
Waveshaper_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Removes a constant offset.
Dc_Removal_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Passes the sound through an FFT and back.
Fft_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// Lowers what it's on while another voice is loud.
Duck_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// An 8-band equalizer.
Eq_Filter :: struct {
    #as using filter: Soloud_Filter;
}

// What a filter's parameter holds.
Filter_Param_Type :: enum u32 {
    FLOAT :: 0;
    INT :: 1;
    BOOL :: 2;
}

// As for sources, these use one type's entry point: the targets are virtual and every filter derives only from Filter.

// Frees the filter and zeroes it. Safe twice, and on a zero or failed value. It takes any kind of filter. No voice may be
// using it any more.
//
// ```jai
// echo := make_echo_filter(0.1);
// close(*echo);
// assert(echo.ptr == null);
// close(*echo);
// ```
close :: (filter: *Soloud_Filter) {
    if filter.ptr C.BassboostFilter_destroy(filter.ptr);
    filter.* = .{};
}

// How many parameters the filter has.
filter_param_count :: (filter: Soloud_Filter) -> int {
    if !filter_open(filter, "filter_param_count") return 0;
    return C.BassboostFilter_getParamCount(filter.ptr);
} @UseResult

// A parameter's name. Static; empty if there's no such parameter.
filter_param_name :: (filter: Soloud_Filter, index: int) -> string {
    if !filter_open(filter, "filter_param_name") return "";
    return to_string(C.BassboostFilter_getParamName(filter.ptr, to_u32(index)));
} @UseResult

// What a parameter holds.
filter_param_type :: (filter: Soloud_Filter, index: int) -> Filter_Param_Type {
    if !filter_open(filter, "filter_param_type") return .FLOAT;
    return cast(Filter_Param_Type) C.BassboostFilter_getParamType(filter.ptr, to_u32(index));
} @UseResult

// A parameter's largest value.
filter_param_max :: (filter: Soloud_Filter, index: int) -> float32 {
    if !filter_open(filter, "filter_param_max") return 0;
    return C.BassboostFilter_getParamMax(filter.ptr, to_u32(index));
} @UseResult

// A parameter's smallest value.
filter_param_min :: (filter: Soloud_Filter, index: int) -> float32 {
    if !filter_open(filter, "filter_param_min") return 0;
    return C.BassboostFilter_getParamMin(filter.ptr, to_u32(index));
} @UseResult

// Which response a [Biquad_Filter] has.
Biquad_Type :: enum s32 {
    LOWPASS :: 0;
    HIGHPASS :: 1;
    BANDPASS :: 2;
}

// Makes a resonant filter. Release it with [close], even on failure.
make_biquad_filter :: (type: Biquad_Type, frequency: float32, resonance: float32 = 2) -> Biquad_Filter, Soloud_Error {
    f := Biquad_Filter.{ filter = .{ ptr = C.BiquadResonantFilter_create() } };
    return f, check(C.BiquadResonantFilter_setParams(f.ptr, cast(s32) type, frequency, resonance));
} @Opens

// Makes an echo. `filter` is how much of the echo goes through a simple lowpass, 0 to 1. Release it with [close], even on
// failure.
make_echo_filter :: (delay: float32, decay: float32 = 0.7, filter: float32 = 0) -> Echo_Filter, Soloud_Error {
    f := Echo_Filter.{ filter = .{ ptr = C.EchoFilter_create() } };
    return f, check(C.EchoFilter_setParamsEx(f.ptr, delay, decay, filter));
} @Opens

// Makes a lo-fi filter. Release it with [close], even on failure.
make_lofi_filter :: (sample_rate: float32, bit_depth: float32) -> Lofi_Filter, Soloud_Error {
    f := Lofi_Filter.{ filter = .{ ptr = C.LofiFilter_create() } };
    return f, check(C.LofiFilter_setParams(f.ptr, sample_rate, bit_depth));
} @Opens

// Makes a flanger. Release it with [close], even on failure.
make_flanger_filter :: (delay: float32 = 0.005, frequency: float32 = 10) -> Flanger_Filter, Soloud_Error {
    f := Flanger_Filter.{ filter = .{ ptr = C.FlangerFilter_create() } };
    return f, check(C.FlangerFilter_setParams(f.ptr, delay, frequency));
} @Opens

// Makes a reverb. Release it with [close], even on failure.
make_freeverb_filter :: (freeze := false, room_size: float32 = 0.5, damp: float32 = 0.5, width: float32 = 1) -> Freeverb_Filter, Soloud_Error {
    f := Freeverb_Filter.{ filter = .{ ptr = C.FreeverbFilter_create() } };
    return f, check(C.FreeverbFilter_setParams(f.ptr, ifx freeze then 1.0 else 0.0, room_size, damp, width));
} @Opens

// Makes a bass boost. Release it with [close], even on failure.
make_bassboost_filter :: (boost: float32 = 2) -> Bassboost_Filter, Soloud_Error {
    f := Bassboost_Filter.{ filter = .{ ptr = C.BassboostFilter_create() } };
    return f, check(C.BassboostFilter_setParams(f.ptr, boost));
} @Opens

// Makes a robot voice. Release it with [close].
make_robotize_filter :: (frequency: float32 = 30, wave := Wave_Shape.SQUARE) -> Robotize_Filter {
    f := Robotize_Filter.{ filter = .{ ptr = C.RobotizeFilter_create() } };
    C.RobotizeFilter_setParams(f.ptr, frequency, cast(s32) wave);
    return f;
} @Opens

// Makes a waveshaper. Release it with [close], even on failure.
make_waveshaper_filter :: (amount: float32 = 0) -> Waveshaper_Filter, Soloud_Error {
    f := Waveshaper_Filter.{ filter = .{ ptr = C.WaveShaperFilter_create() } };
    return f, check(C.WaveShaperFilter_setParams(f.ptr, amount));
} @Opens

// Makes a DC remover. Release it with [close], even on failure.
make_dc_removal_filter :: (length: float32 = 0.1) -> Dc_Removal_Filter, Soloud_Error {
    f := Dc_Removal_Filter.{ filter = .{ ptr = C.DCRemovalFilter_create() } };
    return f, check(C.DCRemovalFilter_setParamsEx(f.ptr, length));
} @Opens

// Makes an FFT filter. Release it with [close].
make_fft_filter :: () -> Fft_Filter {
    return .{ filter = .{ ptr = C.FFTFilter_create() } };
} @Opens

// Makes a filter that ducks whatever it's on while `listen_to` is loud. Release it with [close], even on failure. The
// engine must outlive it.
make_duck_filter :: (engine: Soloud, listen_to: Voice, on_ramp: float32 = 0.1, off_ramp: float32 = 0.5, level: float32 = 0.1) -> Duck_Filter, Soloud_Error {
    f := Duck_Filter.{ filter = .{ ptr = C.soloud_shim_DuckFilter_create() } };
    if !engine.ptr return f, not_open("make_duck_filter", "engine");
    return f, check(C.soloud_shim_DuckFilter_setParams(f.ptr, engine.ptr, listen_to.handle, on_ramp, off_ramp, level));
} @Opens

// Makes an 8-band equalizer, each band 1 by default. Set a band's volume with [set_band]. Release it with [close].
//
// ```jai
// eq := make_eq_filter();
// defer close(*eq);
// assert(set_band(eq, 1, 0.5).kind == .NONE);
// assert(set_band(eq, 9, 0.5).kind == .INVALID_PARAMETER);
// ```
make_eq_filter :: () -> Eq_Filter {
    return .{ filter = .{ ptr = C.soloud_shim_EqFilter_create() } };
} @Opens

// Sets one band's volume, 0 to 4, of bands 1 to 8.
set_band :: (eq: Eq_Filter, band: int, volume: float32) -> Soloud_Error {
    if !eq.ptr return not_open("set_band", "Eq_Filter");
    return check(C.soloud_shim_EqFilter_setParam(eq.ptr, to_u32(band), volume));
}

// Live parameters of a [Biquad_Filter]. Pass one of these or a plain number as `param`, as in
// `set_filter_parameter(voice, 0, Biquad_Param.FREQUENCY, 500)`. Every filter's parameter 0 is its wet/dry mix.
Biquad_Param :: enum u32 {
    WET :: 0;
    TYPE :: 1;
    FREQUENCY :: 2;
    RESONANCE :: 3;
}

// Live parameters of an [Echo_Filter].
Echo_Param :: enum u32 {
    WET :: 0;
    DELAY :: 1;
    DECAY :: 2;
    FILTER :: 3;
}

// Live parameters of a [Flanger_Filter].
Flanger_Param :: enum u32 {
    WET :: 0;
    DELAY :: 1;
    FREQ :: 2;
}

// Live parameters of a [Freeverb_Filter].
Freeverb_Param :: enum u32 {
    WET :: 0;
    FREEZE :: 1;
    ROOMSIZE :: 2;
    DAMP :: 3;
    WIDTH :: 4;
}

// Live parameters of a [Lofi_Filter].
Lofi_Param :: enum u32 {
    WET :: 0;
    SAMPLERATE :: 1;
    BITDEPTH :: 2;
}

// Live parameters of a [Bassboost_Filter].
Bassboost_Param :: enum u32 {
    WET :: 0;
    BOOST :: 1;
}

// Live parameters of a [Robotize_Filter].
Robotize_Param :: enum u32 {
    WET :: 0;
    FREQ :: 1;
    WAVE :: 2;
}

// Live parameters of a [Waveshaper_Filter].
Waveshaper_Param :: enum u32 {
    WET :: 0;
    AMOUNT :: 1;
}

// On a voice: sets a parameter of the filter in one of its source's slots.
set_filter_parameter :: (voice: Voice, slot: int, param: $E, value: float32)
#modify {
    return is_filter_param(E, "set_filter_parameter");
}

{
    if voice.engine C.Soloud_setFilterParameter(voice.engine, voice.handle, to_u32(slot), param_index(param), value);
}

// On a voice: reads a parameter. SoLoud gives 1 if the voice has no filter in that slot.
get_filter_parameter :: (voice: Voice, slot: int, param: $E) -> float32
#modify {
    return is_filter_param(E, "get_filter_parameter");
}

{
    if !voice.engine return 0;
    return C.Soloud_getFilterParameter(voice.engine, voice.handle, to_u32(slot), param_index(param));
} @UseResult

// On a voice: fades a parameter to a value.
fade_filter_parameter :: (voice: Voice, slot: int, param: $E, to: float32, seconds: float64)
#modify {
    return is_filter_param(E, "fade_filter_parameter");
}

{
    if voice.engine C.Soloud_fadeFilterParameter(voice.engine, voice.handle, to_u32(slot), param_index(param), to, seconds);
}

// On a voice: swings a parameter between two values, once every `seconds`.
oscillate_filter_parameter :: (voice: Voice, slot: int, param: $E, from: float32, to: float32, seconds: float64)
#modify {
    return is_filter_param(E, "oscillate_filter_parameter");
}

{
    if voice.engine C.Soloud_oscillateFilterParameter(voice.engine, voice.handle, to_u32(slot), param_index(param), from, to, seconds);
}

// Puts a filter over the whole mix, in a slot from 0 to 7. To empty a slot, use [clear_global_filter].
set_global_filter :: (engine: Soloud, slot: int, filter: Soloud_Filter) {
    if engine_open(engine, "set_global_filter") && filter_open(filter, "set_global_filter") C.Soloud_setGlobalFilter(engine.ptr, to_u32(slot), filter.ptr);
}

// Empties one of the slots over the whole mix.
clear_global_filter :: (engine: Soloud, slot: int) {
    if engine_open(engine, "clear_global_filter") C.Soloud_setGlobalFilter(engine.ptr, to_u32(slot), null);
}

// On the engine: sets a parameter of a global filter.
set_filter_parameter :: (engine: Soloud, slot: int, param: $E, value: float32)
#modify {
    return is_filter_param(E, "set_filter_parameter");
}

{
    if engine_open(engine, "set_filter_parameter") C.Soloud_setFilterParameter(engine.ptr, 0, to_u32(slot), param_index(param), value);
}

// On the engine: reads a parameter of a global filter. SoLoud gives 1 if that slot is empty.
get_filter_parameter :: (engine: Soloud, slot: int, param: $E) -> float32
#modify {
    return is_filter_param(E, "get_filter_parameter");
}

{
    if !engine_open(engine, "get_filter_parameter") return 0;
    return C.Soloud_getFilterParameter(engine.ptr, 0, to_u32(slot), param_index(param));
} @UseResult

// On the engine: fades a parameter of a global filter to a value.
fade_filter_parameter :: (engine: Soloud, slot: int, param: $E, to: float32, seconds: float64)
#modify {
    return is_filter_param(E, "fade_filter_parameter");
}

{
    if engine_open(engine, "fade_filter_parameter") C.Soloud_fadeFilterParameter(engine.ptr, 0, to_u32(slot), param_index(param), to, seconds);
}

// On the engine: swings a parameter of a global filter between two values, once every `seconds`.
oscillate_filter_parameter :: (engine: Soloud, slot: int, param: $E, from: float32, to: float32, seconds: float64)
#modify {
    return is_filter_param(E, "oscillate_filter_parameter");
}

{
    if engine_open(engine, "oscillate_filter_parameter") C.Soloud_oscillateFilterParameter(engine.ptr, 0, to_u32(slot), param_index(param), from, to, seconds);
}

#scope_file

check :: (result: s32) -> Soloud_Error {
    if result == 0 return .{};
    kind := Soloud_Error_Kind.UNKNOWN_ERROR;
    if result > 0 && result < cast(s32) Soloud_Error_Kind.UNKNOWN_ERROR kind = cast(Soloud_Error_Kind) result;
    return .{ kind, result, error_string(kind) };
}

// A mistake caught here, before C.
invalid :: (message: string) -> Soloud_Error {
    return .{ .INVALID_PARAMETER, cast(s32) Soloud_Error_Kind.INVALID_PARAMETER, message };
}

not_open :: (call: string, what: string) -> Soloud_Error {
    return invalid(tprint("soloud.%: this % isn't open", call, what));
}

too_long :: (call: string, count: int) -> Soloud_Error {
    return invalid(tprint("soloud.%: % is more than SoLoud's 32-bit lengths can hold", call, count));
}

// These stop a call on a zero or closed handle before C reads through a null pointer. With asserts compiled out, or a
// handler that returns, the call does nothing.
engine_open :: (engine: Soloud, call: string, loc := #caller_location) -> bool {
    assert(engine.ptr != null, "soloud.%: this engine isn't open; call init first", call, loc = loc);
    return engine.ptr != null;
}

source_open :: (source: Audio_Source, call: string, loc := #caller_location) -> bool {
    assert(source.ptr != null, "soloud.%: this source isn't open; it's zero, or has been closed", call, loc = loc);
    return source.ptr != null;
}

filter_open :: (filter: Soloud_Filter, call: string, loc := #caller_location) -> bool {
    assert(filter.ptr != null, "soloud.%: this filter isn't open; it's zero, or has been closed", call, loc = loc);
    return filter.ptr != null;
}

// SoLoud's lengths are 32-bit.
fits :: (count: int) -> bool {
    return count <= U32_MAX;
}

// What every raw sample format needs. SoLoud takes any number of channels, though the engine's limit is 8, and then
// overruns its buffers when the sound plays.
check_raw_samples :: (wav: Soloud_Wav, count: int, sample_rate: int, channels: int) -> Soloud_Error {
    if !wav.ptr return not_open("set_samples", "Soloud_Wav");
    if !fits(count) return too_long("set_samples", count);
    if sample_rate <= 0 return invalid(tprint("soloud.set_samples: sample rate must be positive, not %", sample_rate));
    if channels < 1 || channels > 8 return invalid(tprint("soloud.set_samples: channels must be from 1 to 8, not %", channels));
    return .{};
}

// An out-of-range number becomes the largest value, which SoLoud refuses or ignores as it does any other slot, channel
// or band it doesn't have.
to_u32 :: (value: int) -> u32 {
    if value < 0 || value > U32_MAX return U32_MAX;
    return cast(u32) value;
}

// The same for C's int: a negative value, which SoLoud refuses.
to_s32 :: (value: int) -> s32 {
    if value < 0 || value > S32_MAX return -1;
    return cast(s32) value;
}

param_index :: (param: $E) -> u32 {
    return to_u32(cast(int) param);
}

// For #modify: a parameter is one of the *_Param enums, or a plain number.
is_filter_param :: (param: Type, call: string) -> bool, string {
    info := cast(*Type_Info) param;
    if info.type == .ENUM || info.type == .INTEGER return true, "";
    return false, tprint("soloud.%: `param` is a %; use a parameter enum such as Biquad_Param.FREQUENCY, or a plain number", call, param);
}

view_256 :: (data: *float32) -> [] float32 {
    view: [] float32;
    view.data = data;
    view.count = 256;
    return view;
}
