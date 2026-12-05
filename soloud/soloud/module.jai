// SoLoud audio engine, statically linked, with a Jai-flavoured API.
//
//     #import "soloud";
//
//     engine: Soloud;
//     err := init(*engine);                                     // a real device; see init_or_null for headless use
//     if err.code { log_error("%", err.message); return; }
//     defer deinit(*engine);
//
//     speech := make_speech("Hello from Jai");
//     defer destroy(speech);
//     voice := play(engine, speech, volume = 0.8);
//     set_pan(voice, -0.5);
//     fade_volume(voice, 0, 2.0);
//
// Rendering offline, with no audio device:
//
//     init(*engine, .NULL_DRIVER);
//     play(engine, speech);
//     samples := render_until_finished(engine, max_seconds = 30);   // interleaved stereo float32; array_free when done
//
// Procedures that can fail return a [Soloud_Error] last; its `code` is `.OK` (zero) on success.
//
// A source may be destroyed after its engine, so `defer` order doesn't matter. Once its engine is gone, though, `destroy`
// is the only thing you can do with a source: upstream's sources keep a pointer to the engine that played them.
//
// The whole C API stays available as `C`, with upstream's names: `C.Soloud_getVersion(...)`.

C :: #import,file "c.jai";

#scope_module
#import "Basic";
#import "Math";
#scope_export

// ---- Errors -------------------------------------------------------------------------------------------------------

Soloud_Code :: enum s32 {
    OK                :: 0;
    INVALID_PARAMETER :: 1;
    FILE_NOT_FOUND    :: 2;
    FILE_LOAD_FAILED  :: 3;
    DLL_NOT_FOUND     :: 4;
    OUT_OF_MEMORY     :: 5;
    NOT_IMPLEMENTED   :: 6;
    UNKNOWN_ERROR     :: 7;
}

// `message` is SoLoud's own text from getErrorString. It is a static string, so there's nothing to free.
Soloud_Error :: struct {
    code: Soloud_Code;
    message: string;
}

// The text SoLoud has for a result code.
error_string :: (code: Soloud_Code) -> string {
    // getErrorString is an instance method that uses no state. Loaders can fail before any engine exists.
    temporary := C.Soloud_create();
    defer C.Soloud_destroy(temporary);
    return to_string(C.Soloud_getErrorString(temporary, cast(s32) code));
}

// ---- Engine -------------------------------------------------------------------------------------------------------

Soloud_Backend :: enum u32 {
    AUTO          :: 0;
    SDL1          :: 1;
    SDL2          :: 2;
    PORTAUDIO     :: 3;
    WINMM         :: 4;
    XAUDIO2       :: 5;
    WASAPI        :: 6;
    ALSA          :: 7;
    JACK          :: 8;
    OSS           :: 9;
    OPENAL        :: 10;
    COREAUDIO     :: 11;
    OPENSLES      :: 12;
    VITA_HOMEBREW :: 13;
    MINIAUDIO     :: 14;
    NOSOUND       :: 15;
    NULL_DRIVER   :: 16;
}

Soloud_Flags :: enum_flags u32 {
    CLIP_ROUNDOFF          :: 1;
    ENABLE_VISUALIZATION   :: 2;
    LEFT_HANDED_3D         :: 4;
    NO_FPU_REGISTER_CHANGE :: 8;
}

Soloud_Resampler :: enum u32 {
    POINT      :: 0;
    LINEAR     :: 1;
    CATMULLROM :: 2;
}

// The audio engine. Pass it by value; only `init` and `deinit` change it.
Soloud :: struct {
    ptr: *void;
}

// Which backends this build has:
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
init :: (engine: *Soloud, backend := Soloud_Backend.AUTO, flags := Soloud_Flags.CLIP_ROUNDOFF, sample_rate: u32 = 0, buffer_size: u32 = 0, channels: u32 = 2) -> Soloud_Error {
    deinit(engine);
    final_flags := flags;
    if backend == .NULL_DRIVER final_flags |= .NO_FPU_REGISTER_CHANGE;
    engine.ptr = C.Soloud_create();
    C.soloud_shim_engine_created(engine.ptr);
    result := check(C.Soloud_initEx(engine.ptr, cast(u32) final_flags, cast(u32) backend, sample_rate, buffer_size, channels));
    if result.code deinit(engine);
    return result;
}

// Tries a real device, then falls back to the null driver. `is_null` tells you which you got. The error is non-OK only
// if the null driver failed too, which takes invalid arguments.
init_or_null :: (engine: *Soloud, flags := Soloud_Flags.CLIP_ROUNDOFF, sample_rate: u32 = 0, buffer_size: u32 = 0, channels: u32 = 2) -> is_null: bool, Soloud_Error {
    err := init(engine, .AUTO, flags, sample_rate, buffer_size, channels);
    if !err.code return false, err;
    err = init(engine, .NULL_DRIVER, flags, sample_rate, buffer_size, channels);
    return true, err;
}

deinit :: (engine: *Soloud) {
    if !engine.ptr return;
    C.soloud_shim_engine_destroyed(engine.ptr);
    C.Soloud_deinit(engine.ptr);
    C.Soloud_destroy(engine.ptr);
    engine.ptr = null;
}

backend_id          :: (engine: Soloud) -> Soloud_Backend { return cast(Soloud_Backend) C.Soloud_getBackendId(engine.ptr); }
backend_name        :: (engine: Soloud) -> string { return to_string(C.Soloud_getBackendString(engine.ptr)); }
backend_channels    :: (engine: Soloud) -> u32 { return C.Soloud_getBackendChannels(engine.ptr); }
backend_sample_rate :: (engine: Soloud) -> u32 { return C.Soloud_getBackendSamplerate(engine.ptr); }
backend_buffer_size :: (engine: Soloud) -> u32 { return C.Soloud_getBackendBufferSize(engine.ptr); }
// SoLoud's version number, such as 202002.
soloud_version      :: (engine: Soloud) -> u32 { return C.Soloud_getVersion(engine.ptr); }

set_global_volume       :: (engine: Soloud, volume: float32) { C.Soloud_setGlobalVolume(engine.ptr, volume); }
get_global_volume       :: (engine: Soloud) -> float32 { return C.Soloud_getGlobalVolume(engine.ptr); }
fade_global_volume      :: (engine: Soloud, to: float32, seconds: float64) { C.Soloud_fadeGlobalVolume(engine.ptr, to, seconds); }
oscillate_global_volume :: (engine: Soloud, from: float32, to: float32, seconds: float64) { C.Soloud_oscillateGlobalVolume(engine.ptr, from, to, seconds); }
// The scaler after clipping, 0.95 by default. Set it to 1 to keep levels exact.
set_post_clip_scaler    :: (engine: Soloud, scaler: float32) { C.Soloud_setPostClipScaler(engine.ptr, scaler); }
get_post_clip_scaler    :: (engine: Soloud) -> float32 { return C.Soloud_getPostClipScaler(engine.ptr); }
set_main_resampler      :: (engine: Soloud, resampler: Soloud_Resampler) { C.Soloud_setMainResampler(engine.ptr, cast(u32) resampler); }
get_main_resampler      :: (engine: Soloud) -> Soloud_Resampler { return cast(Soloud_Resampler) C.Soloud_getMainResampler(engine.ptr); }

stop_all  :: (engine: Soloud) { C.Soloud_stopAll(engine.ptr); }
pause_all :: (engine: Soloud, paused := true) { C.Soloud_setPauseAll(engine.ptr, cast(s32) paused); }

// How many voices exist, audible or not.
voice_count             :: (engine: Soloud) -> u32 { return C.Soloud_getVoiceCount(engine.ptr); }
active_voice_count      :: (engine: Soloud) -> u32 { return C.Soloud_getActiveVoiceCount(engine.ptr); }
max_active_voice_count  :: (engine: Soloud) -> u32 { return C.Soloud_getMaxActiveVoiceCount(engine.ptr); }
set_max_active_voice_count :: (engine: Soloud, count: u32) -> Soloud_Error { return check(C.Soloud_setMaxActiveVoiceCount(engine.ptr, count)); }
// How many voices are playing this source.
count_voices            :: (engine: Soloud, source: Audio_Source) -> s32 { return C.Soloud_countAudioSource(engine.ptr, source.ptr); }

set_speaker_position :: (engine: Soloud, channel: u32, position: Vector3) -> Soloud_Error {
    return check(C.Soloud_setSpeakerPosition(engine.ptr, channel, position.x, position.y, position.z));
}
get_speaker_position :: (engine: Soloud, channel: u32) -> Vector3, Soloud_Error {
    p: Vector3;
    err := check(C.Soloud_getSpeakerPosition(engine.ptr, channel, *p.x, *p.y, *p.z));
    return p, err;
}

// Visualization data needs the .ENABLE_VISUALIZATION flag, or this call. The views are SoLoud's and hold 256 values
// until the next mix; copy them if you want to keep them.
set_visualization  :: (engine: Soloud, enabled := true) { C.Soloud_setVisualizationEnable(engine.ptr, cast(s32) enabled); }
calc_fft           :: (engine: Soloud) -> [] float32 { return view_256(C.Soloud_calcFFT(engine.ptr)); }
get_wave           :: (engine: Soloud) -> [] float32 { return view_256(C.Soloud_getWave(engine.ptr)); }
approximate_volume :: (engine: Soloud, channel: u32) -> float32 { return C.Soloud_getApproximateVolume(engine.ptr, channel); }

// ---- Rendering ----------------------------------------------------------------------------------------------------

// Fills `buffer` with interleaved float32 frames, `backend_channels` per frame, and moves the engine's clock forward by
// that much audio. Any length works: it's mixed in blocks SoLoud's scratch space can take. Returns the number of frames;
// values left over after the last whole frame are set to zero.
//
// This is for the .NULL_DRIVER. A real backend's own thread is mixing as well, and the two would share the clock.
mix :: (engine: Soloud, buffer: [] float32) -> frames: int {
    channels := cast(int) backend_channels(engine);
    block := cast(int) backend_buffer_size(engine);
    frames := buffer.count / channels;
    done := 0;
    while done < frames {
        n := min(frames - done, block);
        C.Soloud_mix(engine.ptr, buffer.data + done * channels, cast(u32) n);
        done += n;
    }
    for frames * channels .. buffer.count - 1 buffer[it] = 0;
    return frames;
}

// The same with interleaved 16-bit output.
mix :: (engine: Soloud, buffer: [] s16) -> frames: int {
    channels := cast(int) backend_channels(engine);
    block := cast(int) backend_buffer_size(engine);
    frames := buffer.count / channels;
    done := 0;
    while done < frames {
        n := min(frames - done, block);
        C.Soloud_mixSigned16(engine.ptr, buffer.data + done * channels, cast(u32) n);
        done += n;
    }
    for frames * channels .. buffer.count - 1 buffer[it] = 0;
    return frames;
}

// Mixes the given time into a new interleaved buffer. Release it with array_free.
render :: (engine: Soloud, seconds: float64) -> [] float32 {
    frames := cast(int) (seconds * cast(float64) backend_sample_rate(engine) + 0.5);
    buffer := NewArray(frames * cast(int) backend_channels(engine), float32, initialized = false);
    mix(engine, buffer);
    return buffer;
}

// Mixes until no voice is left, or until `max_seconds` have been rendered, into a new interleaved buffer. Release it
// with array_free. A looping or paused voice never finishes, so it gets you `max_seconds` of audio.
render_until_finished :: (engine: Soloud, max_seconds: float64) -> [] float32 {
    channels := cast(int) backend_channels(engine);
    block := cast(int) backend_buffer_size(engine);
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
}

// ---- Audio sources ------------------------------------------------------------------------------------------------

// What every kind of source shares. Wav, Speech, Bus and the rest convert to this implicitly, so the procedures here
// take any of them.
//
// Sources are small handles: copying one doesn't copy the sound. Release each with `destroy`.
Audio_Source :: struct {
    ptr: *void;
}

Wav        :: struct { #as using source: Audio_Source; }
Wav_Stream :: struct { #as using source: Audio_Source; }
Speech     :: struct { #as using source: Audio_Source; }
Sfxr       :: struct { #as using source: Audio_Source; }
Noise      :: struct { #as using source: Audio_Source; }
Monotone   :: struct { #as using source: Audio_Source; }
Ted_Sid    :: struct { #as using source: Audio_Source; }
Vic        :: struct { #as using source: Audio_Source; }
Vizsn      :: struct { #as using source: Audio_Source; }
Bus        :: struct { #as using source: Audio_Source; }
Queue      :: struct { #as using source: Audio_Source; }

Attenuation_Model :: enum u32 {
    NONE        :: 0;
    INVERSE     :: 1;
    LINEAR      :: 2;
    EXPONENTIAL :: 3;
}

// These all go through one type's C entry point. The C API has a copy of each per type, and every copy calls the same
// AudioSource member after a pointer cast, or a virtual one that dispatches on the object. The sources are all
// single-inheritance from AudioSource, so the cast changes nothing: the C API's own `Soloud_play` relies on that too.

// Stops the source's voices, if its engine still exists, and frees it.
destroy :: (source: Audio_Source) { if source.ptr C.soloud_shim_source_destroy(source.ptr); }

set_volume              :: (source: Audio_Source, volume: float32) { C.Wav_setVolume(source.ptr, volume); }
set_looping             :: (source: Audio_Source, looping := true) { C.Wav_setLooping(source.ptr, cast(s32) looping); }
set_auto_stop           :: (source: Audio_Source, auto_stop := true) { C.Wav_setAutoStop(source.ptr, cast(s32) auto_stop); }
set_loop_point          :: (source: Audio_Source, seconds: float64) { C.Wav_setLoopPoint(source.ptr, seconds); }
get_loop_point          :: (source: Audio_Source) -> float64 { return C.Wav_getLoopPoint(source.ptr); }
set_inaudible_behavior  :: (source: Audio_Source, must_tick: bool, kill: bool) { C.Wav_setInaudibleBehavior(source.ptr, cast(s32) must_tick, cast(s32) kill); }
set_3d_min_max_distance :: (source: Audio_Source, min_distance: float32, max_distance: float32) { C.Wav_set3dMinMaxDistance(source.ptr, min_distance, max_distance); }
set_3d_attenuation      :: (source: Audio_Source, model: Attenuation_Model, rolloff: float32) { C.Wav_set3dAttenuation(source.ptr, cast(u32) model, rolloff); }
set_3d_doppler_factor   :: (source: Audio_Source, factor: float32) { C.Wav_set3dDopplerFactor(source.ptr, factor); }
set_3d_listener_relative :: (source: Audio_Source, relative := true) { C.Wav_set3dListenerRelative(source.ptr, cast(s32) relative); }
set_3d_distance_delay   :: (source: Audio_Source, delay := true) { C.Wav_set3dDistanceDelay(source.ptr, cast(s32) delay); }
// Stops every voice playing this source.
stop                    :: (source: Audio_Source) { C.Wav_stop(source.ptr); }

// Puts a filter in one of the source's slots, 0 to 7, for voices started after this. The filter must outlive them.
set_filter   :: (source: Audio_Source, slot: u32, filter: Filter) { C.Wav_setFilter(source.ptr, slot, filter.ptr); }
clear_filter :: (source: Audio_Source, slot: u32) { C.Wav_setFilter(source.ptr, slot, null); }

// ---- Wav: fully decoded in memory ---------------------------------------------------------------------------------

// A sound decoded into memory, from WAV, FLAC, MP3 or Ogg Vorbis.
make_wav :: () -> Wav {
    return .{source = .{ptr = C.Wav_create()}};
}

load_wav :: (path: string) -> Wav, Soloud_Error {
    wav := make_wav();
    err := load(wav, path);
    return wav, err;
}

// From the bytes of an encoded file. They're decoded right away, so `data` needn't stay around.
load_wav :: (data: [] u8) -> Wav, Soloud_Error {
    wav := make_wav();
    err := load(wav, data);
    return wav, err;
}

// From raw samples, which are copied. Multi-channel samples are not interleaved: all of channel 0, then all of channel 1.
wav_from_samples :: (samples: [] float32, sample_rate: float32 = 44100, channels: u32 = 1) -> Wav, Soloud_Error {
    wav := make_wav();
    err := set_samples(wav, samples, sample_rate, channels);
    return wav, err;
}
wav_from_samples :: (samples: [] s16, sample_rate: float32 = 44100, channels: u32 = 1) -> Wav, Soloud_Error {
    wav := make_wav();
    err := set_samples(wav, samples, sample_rate, channels);
    return wav, err;
}
// Unsigned 8-bit: 128 is silence.
wav_from_samples :: (samples: [] u8, sample_rate: float32 = 44100, channels: u32 = 1) -> Wav, Soloud_Error {
    wav := make_wav();
    err := set_samples(wav, samples, sample_rate, channels);
    return wav, err;
}

load :: (wav: Wav, path: string) -> Soloud_Error {
    return check(C.Wav_load(wav.ptr, temp_c_string(path)));
}
load :: (wav: Wav, data: [] u8) -> Soloud_Error {
    if !fits(data.count) return invalid_parameter();
    return check(C.Wav_loadMemEx(wav.ptr, data.data, cast(u32) data.count, 0, 0));
}
set_samples :: (wav: Wav, samples: [] float32, sample_rate: float32 = 44100, channels: u32 = 1) -> Soloud_Error {
    if !fits(samples.count) return invalid_parameter();
    return check(C.Wav_loadRawWaveEx(wav.ptr, samples.data, cast(u32) samples.count, sample_rate, channels, 1, 0));
}
set_samples :: (wav: Wav, samples: [] s16, sample_rate: float32 = 44100, channels: u32 = 1) -> Soloud_Error {
    if !fits(samples.count) return invalid_parameter();
    return check(C.Wav_loadRawWave16Ex(wav.ptr, samples.data, cast(u32) samples.count, sample_rate, channels));
}
set_samples :: (wav: Wav, samples: [] u8, sample_rate: float32 = 44100, channels: u32 = 1) -> Soloud_Error {
    if !fits(samples.count) return invalid_parameter();
    return check(C.Wav_loadRawWave8Ex(wav.ptr, samples.data, cast(u32) samples.count, sample_rate, channels));
}
get_length :: (wav: Wav) -> seconds: float64 { return C.Wav_getLength(wav.ptr); }

// ---- Wav_Stream: decoded while playing ----------------------------------------------------------------------------

make_wav_stream :: () -> Wav_Stream {
    return .{source = .{ptr = C.WavStream_create()}};
}

load_wav_stream :: (path: string) -> Wav_Stream, Soloud_Error {
    stream := make_wav_stream();
    err := load(stream, path);
    return stream, err;
}

// The bytes are copied, because they are read for as long as the stream plays.
load_wav_stream :: (data: [] u8) -> Wav_Stream, Soloud_Error {
    stream := make_wav_stream();
    err := load(stream, data);
    return stream, err;
}

load :: (stream: Wav_Stream, path: string) -> Soloud_Error {
    return check(C.WavStream_load(stream.ptr, temp_c_string(path)));
}
load :: (stream: Wav_Stream, data: [] u8) -> Soloud_Error {
    if !fits(data.count) return invalid_parameter();
    return check(C.WavStream_loadMemEx(stream.ptr, data.data, cast(u32) data.count, 1, 1));
}
// Reads the whole file into memory first, so it isn't read from disk during playback.
load_to_memory :: (stream: Wav_Stream, path: string) -> Soloud_Error {
    return check(C.WavStream_loadToMem(stream.ptr, temp_c_string(path)));
}
get_length :: (stream: Wav_Stream) -> seconds: float64 { return C.WavStream_getLength(stream.ptr); }

// ---- Speech -------------------------------------------------------------------------------------------------------

Speech_Waveform :: enum s32 {
    SAW      :: 0;
    TRIANGLE :: 1;
    SIN      :: 2;
    SQUARE   :: 3;
    PULSE    :: 4;
    NOISE    :: 5;
    WARBLE   :: 6;
}

// A formant speech synthesizer for English text. It's unmistakably a robot.
make_speech :: (text := "") -> Speech, Soloud_Error {
    speech := Speech.{source = .{ptr = C.Speech_create()}};
    err: Soloud_Error;
    if text err = set_text(speech, text);
    return speech, err;
}

set_text :: (speech: Speech, text: string) -> Soloud_Error {
    return check(C.Speech_setText(speech.ptr, temp_c_string(text)));
}

set_params :: (speech: Speech, base_frequency: u32 = 1330, base_speed: float32 = 10, base_declination: float32 = 0.5, waveform := Speech_Waveform.TRIANGLE) -> Soloud_Error {
    return check(C.Speech_setParamsEx(speech.ptr, base_frequency, base_speed, base_declination, cast(s32) waveform));
}

// ---- Sfxr ---------------------------------------------------------------------------------------------------------

Sfxr_Preset :: enum s32 {
    COIN      :: 0;
    LASER     :: 1;
    EXPLOSION :: 2;
    POWERUP   :: 3;
    HURT      :: 4;
    JUMP      :: 5;
    BLIP      :: 6;
}

// A retro sound effect. The seed picks a variation, and the same seed gives the same sound.
make_sfxr :: (preset: Sfxr_Preset, seed: s32 = 0) -> Sfxr, Soloud_Error {
    sfxr := Sfxr.{source = .{ptr = C.Sfxr_create()}};
    err := load_preset(sfxr, preset, seed);
    return sfxr, err;
}

load_preset :: (sfxr: Sfxr, preset: Sfxr_Preset, seed: s32 = 0) -> Soloud_Error {
    return check(C.Sfxr_loadPreset(sfxr.ptr, cast(s32) preset, seed));
}
// From a parameter file saved by the sfxr tool.
load_params :: (sfxr: Sfxr, path: string) -> Soloud_Error {
    return check(C.Sfxr_loadParams(sfxr.ptr, temp_c_string(path)));
}
load_params :: (sfxr: Sfxr, data: [] u8) -> Soloud_Error {
    if !fits(data.count) return invalid_parameter();
    return check(C.Sfxr_loadParamsMemEx(sfxr.ptr, data.data, cast(u32) data.count, 0, 0));
}
reset_params :: (sfxr: Sfxr) { C.Sfxr_resetParams(sfxr.ptr); }

// ---- Noise, Monotone, TedSid, Vic, Vizsn --------------------------------------------------------------------------

Noise_Type :: enum s32 {
    WHITE    :: 0;
    PINK     :: 1;
    BROWNISH :: 2;
    BLUEISH  :: 3;
}

make_noise :: (type := Noise_Type.WHITE) -> Noise {
    noise := Noise.{source = .{ptr = C.Noise_create()}};
    set_type(noise, type);
    return noise;
}
set_type :: (noise: Noise, type: Noise_Type) { C.Noise_setType(noise.ptr, cast(s32) type); }
set_octave_scale :: (noise: Noise, octaves: [10] float32) {
    o := octaves;
    C.Noise_setOctaveScale(noise.ptr, o[0], o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9]);
}

Wave_Shape :: enum s32 {
    SQUARE   :: 0;
    SAW      :: 1;
    SIN      :: 2;
    TRIANGLE :: 3;
    BOUNCE   :: 4;
    JAWS     :: 5;
    HUMPS    :: 6;
    FSQUARE  :: 7;
    FSAW     :: 8;
}

// A MONOTONE tracker song.
make_monotone :: () -> Monotone { return .{source = .{ptr = C.Monotone_create()}}; }
load :: (song: Monotone, path: string) -> Soloud_Error { return check(C.Monotone_load(song.ptr, temp_c_string(path))); }
load :: (song: Monotone, data: [] u8) -> Soloud_Error {
    if !fits(data.count) return invalid_parameter();
    return check(C.Monotone_loadMemEx(song.ptr, data.data, cast(u32) data.count, 0, 0));
}
set_params :: (song: Monotone, hardware_channels: s32, waveform := Wave_Shape.SQUARE) -> Soloud_Error {
    return check(C.Monotone_setParamsEx(song.ptr, hardware_channels, cast(s32) waveform));
}

// A register dump for the SID or TED chips.
make_ted_sid :: () -> Ted_Sid { return .{source = .{ptr = C.TedSid_create()}}; }
load :: (song: Ted_Sid, path: string) -> Soloud_Error { return check(C.TedSid_load(song.ptr, temp_c_string(path))); }
load :: (song: Ted_Sid, data: [] u8) -> Soloud_Error {
    if !fits(data.count) return invalid_parameter();
    return check(C.TedSid_loadMemEx(song.ptr, data.data, cast(u32) data.count, 0, 0));
}

Vic_Model :: enum s32 {
    PAL  :: 0;
    NTSC :: 1;
}

// The four register numbers of the VIC-20's sound chip.
Vic_Register :: enum s32 {
    BASS    :: 0;
    ALTO    :: 1;
    SOPRANO :: 2;
    NOISE   :: 3;
}

make_vic      :: () -> Vic { return .{source = .{ptr = C.Vic_create()}}; }
set_model     :: (vic: Vic, model: Vic_Model) { C.Vic_setModel(vic.ptr, cast(s32) model); }
get_model     :: (vic: Vic) -> Vic_Model { return cast(Vic_Model) C.Vic_getModel(vic.ptr); }
set_register  :: (vic: Vic, register: Vic_Register, value: u8) { C.Vic_setRegister(vic.ptr, cast(s32) register, value); }
get_register  :: (vic: Vic, register: Vic_Register) -> u8 { return C.Vic_getRegister(vic.ptr, cast(s32) register); }

// A formant synthesizer for Finnish text.
make_vizsn :: (text := "") -> Vizsn {
    vizsn := Vizsn.{source = .{ptr = C.Vizsn_create()}};
    if text set_text(vizsn, text);
    return vizsn;
}
set_text :: (vizsn: Vizsn, text: string) { C.Vizsn_setText(vizsn.ptr, temp_c_string(text)); }

// ---- Bus and Queue ------------------------------------------------------------------------------------------------

// A mixer that is itself a source. Start it with play(engine, bus), then play sounds on it:
//
//     bus := make_bus();
//     bus_voice := play(engine, bus);          // set_volume(bus_voice, ...) now scales all that's on the bus
//     voice := play(bus, wav);
//
// Until the bus is playing, a sound played on it gets the zero Voice.
make_bus :: (channels: u32 = 2) -> Bus, Soloud_Error {
    bus := Bus.{source = .{ptr = C.Bus_create()}};
    err := set_channels(bus, channels);
    return bus, err;
}
set_channels          :: (bus: Bus, channels: u32) -> Soloud_Error { return check(C.Bus_setChannels(bus.ptr, channels)); }
set_visualization     :: (bus: Bus, enabled := true) { C.Bus_setVisualizationEnable(bus.ptr, cast(s32) enabled); }
calc_fft              :: (bus: Bus) -> [] float32 { return view_256(C.Bus_calcFFT(bus.ptr)); }
get_wave              :: (bus: Bus) -> [] float32 { return view_256(C.Bus_getWave(bus.ptr)); }
approximate_volume    :: (bus: Bus, channel: u32) -> float32 { return C.Bus_getApproximateVolume(bus.ptr, channel); }
active_voice_count    :: (bus: Bus) -> u32 { return C.Bus_getActiveVoiceCount(bus.ptr); }
set_resampler         :: (bus: Bus, resampler: Soloud_Resampler) { C.Bus_setResampler(bus.ptr, cast(u32) resampler); }
get_resampler         :: (bus: Bus) -> Soloud_Resampler { return cast(Soloud_Resampler) C.Bus_getResampler(bus.ptr); }
play :: (bus: Bus, source: Audio_Source, volume: float32 = -1, pan: float32 = 0, paused := false) -> Voice {
    handle := C.Bus_playEx(bus.ptr, source.ptr, volume, pan, cast(s32) paused);
    return .{C.soloud_shim_source_engine(bus.ptr), handle};
}
play_clocked :: (bus: Bus, sound_time: float64, source: Audio_Source, volume: float32 = -1, pan: float32 = 0) -> Voice {
    handle := C.Bus_playClockedEx(bus.ptr, sound_time, source.ptr, volume, pan);
    return .{C.soloud_shim_source_engine(bus.ptr), handle};
}
play_3d :: (bus: Bus, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1, paused := false) -> Voice {
    p, v := position, velocity;
    handle := C.Bus_play3dEx(bus.ptr, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, cast(s32) paused);
    return .{C.soloud_shim_source_engine(bus.ptr), handle};
}
play_3d_clocked :: (bus: Bus, sound_time: float64, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1) -> Voice {
    p, v := position, velocity;
    handle := C.Bus_play3dClockedEx(bus.ptr, sound_time, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume);
    return .{C.soloud_shim_source_engine(bus.ptr), handle};
}
// Moves a voice that is already playing onto this bus.
annex                 :: (bus: Bus, voice: Voice) { C.Bus_annexSound(bus.ptr, voice.handle); }

// Plays sources one after the other, without a gap. Set the format, start it with play(engine, queue), then add to it.
make_queue :: (sample_rate: float32 = 44100, channels: u32 = 2) -> Queue, Soloud_Error {
    queue := Queue.{source = .{ptr = C.Queue_create()}};
    err := check(C.Queue_setParamsEx(queue.ptr, sample_rate, channels));
    return queue, err;
}
// The sound must match the queue's format; set_params_from makes sure it does.
play                :: (queue: Queue, source: Audio_Source) -> Soloud_Error { return check(C.Queue_play(queue.ptr, source.ptr)); }
set_params_from     :: (queue: Queue, source: Audio_Source) -> Soloud_Error { return check(C.Queue_setParamsFromAudioSource(queue.ptr, source.ptr)); }
queue_count         :: (queue: Queue) -> u32 { return C.Queue_getQueueCount(queue.ptr); }
is_playing          :: (queue: Queue, source: Audio_Source) -> bool { return C.Queue_isCurrentlyPlaying(queue.ptr, source.ptr) != 0; }

// ---- Playing ------------------------------------------------------------------------------------------------------

// One playing instance of a source. Everything here is safe once the voice has ended, or on the zero Voice: SoLoud
// ignores handles it doesn't know, so getters return zero.
Voice :: struct {
    engine: *void;
    handle: u32;
}

// A negative volume means the source's own volume.
play :: (engine: Soloud, source: Audio_Source, volume: float32 = -1, pan: float32 = 0, paused := false) -> Voice {
    return .{engine.ptr, C.Soloud_playEx(engine.ptr, source.ptr, volume, pan, cast(s32) paused, 0)};
}

// Starts at a precise time on your own clock, for sounds fired from a game loop that must not jitter.
play_clocked :: (engine: Soloud, sound_time: float64, source: Audio_Source, volume: float32 = -1, pan: float32 = 0) -> Voice {
    return .{engine.ptr, C.Soloud_playClockedEx(engine.ptr, sound_time, source.ptr, volume, pan, 0)};
}

// Plays at full volume in all speakers, with no panning or 3D, and protected from being dropped.
play_background :: (engine: Soloud, source: Audio_Source, volume: float32 = -1, paused := false) -> Voice {
    return .{engine.ptr, C.Soloud_playBackgroundEx(engine.ptr, source.ptr, volume, cast(s32) paused, 0)};
}

play_3d :: (engine: Soloud, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1, paused := false) -> Voice {
    p, v := position, velocity;
    return .{engine.ptr, C.Soloud_play3dEx(engine.ptr, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, cast(s32) paused, 0)};
}

play_3d_clocked :: (engine: Soloud, sound_time: float64, source: Audio_Source, position: Vector3, velocity := Vector3.{}, volume: float32 = 1) -> Voice {
    p, v := position, velocity;
    return .{engine.ptr, C.Soloud_play3dClockedEx(engine.ptr, sound_time, source.ptr, p.x, p.y, p.z, v.x, v.y, v.z, volume, 0)};
}

is_valid                 :: (voice: Voice) -> bool { return voice.engine != null && C.Soloud_isValidVoiceHandle(voice.engine, voice.handle) != 0; }
stop                     :: (voice: Voice) { C.Soloud_stop(voice.engine, voice.handle); }
seek                     :: (voice: Voice, seconds: float64) -> Soloud_Error { return check(C.Soloud_seek(voice.engine, voice.handle, seconds)); }

set_volume               :: (voice: Voice, volume: float32) { C.Soloud_setVolume(voice.engine, voice.handle, volume); }
get_volume               :: (voice: Voice) -> float32 { return C.Soloud_getVolume(voice.engine, voice.handle); }
// The volume with the global volume, 3D and faders taken into account.
get_overall_volume       :: (voice: Voice) -> float32 { return C.Soloud_getOverallVolume(voice.engine, voice.handle); }
// -1 is left, 1 is right, with a constant-power law: at 0 each side gets cos(45 degrees).
set_pan                  :: (voice: Voice, pan: float32) { C.Soloud_setPan(voice.engine, voice.handle, pan); }
get_pan                  :: (voice: Voice) -> float32 { return C.Soloud_getPan(voice.engine, voice.handle); }
set_pan_absolute         :: (voice: Voice, left: float32, right: float32) { C.Soloud_setPanAbsolute(voice.engine, voice.handle, left, right); }
set_channel_volume       :: (voice: Voice, channel: u32, volume: float32) { C.Soloud_setChannelVolume(voice.engine, voice.handle, channel, volume); }
// 1 is normal speed, 2 is twice as fast and an octave up.
set_relative_play_speed  :: (voice: Voice, speed: float32) -> Soloud_Error { return check(C.Soloud_setRelativePlaySpeed(voice.engine, voice.handle, speed)); }
get_relative_play_speed  :: (voice: Voice) -> float32 { return C.Soloud_getRelativePlaySpeed(voice.engine, voice.handle); }
set_sample_rate          :: (voice: Voice, sample_rate: float32) { C.Soloud_setSamplerate(voice.engine, voice.handle, sample_rate); }
get_sample_rate          :: (voice: Voice) -> float32 { return C.Soloud_getSamplerate(voice.engine, voice.handle); }
set_pause                :: (voice: Voice, paused := true) { C.Soloud_setPause(voice.engine, voice.handle, cast(s32) paused); }
get_pause                :: (voice: Voice) -> bool { return C.Soloud_getPause(voice.engine, voice.handle) != 0; }
set_protect              :: (voice: Voice, protect := true) { C.Soloud_setProtectVoice(voice.engine, voice.handle, cast(s32) protect); }
get_protect              :: (voice: Voice) -> bool { return C.Soloud_getProtectVoice(voice.engine, voice.handle) != 0; }
set_looping              :: (voice: Voice, looping := true) { C.Soloud_setLooping(voice.engine, voice.handle, cast(s32) looping); }
get_looping              :: (voice: Voice) -> bool { return C.Soloud_getLooping(voice.engine, voice.handle) != 0; }
set_auto_stop            :: (voice: Voice, auto_stop := true) { C.Soloud_setAutoStop(voice.engine, voice.handle, cast(s32) auto_stop); }
get_auto_stop            :: (voice: Voice) -> bool { return C.Soloud_getAutoStop(voice.engine, voice.handle) != 0; }
set_loop_point           :: (voice: Voice, seconds: float64) { C.Soloud_setLoopPoint(voice.engine, voice.handle, seconds); }
get_loop_point           :: (voice: Voice) -> float64 { return C.Soloud_getLoopPoint(voice.engine, voice.handle); }
get_loop_count           :: (voice: Voice) -> u32 { return C.Soloud_getLoopCount(voice.engine, voice.handle); }
set_inaudible_behavior   :: (voice: Voice, must_tick: bool, kill: bool) { C.Soloud_setInaudibleBehavior(voice.engine, voice.handle, cast(s32) must_tick, cast(s32) kill); }
// Silence before the voice starts, in samples.
set_delay_samples        :: (voice: Voice, samples: u32) { C.Soloud_setDelaySamples(voice.engine, voice.handle, samples); }
stream_time              :: (voice: Voice) -> float64 { return C.Soloud_getStreamTime(voice.engine, voice.handle); }
stream_position          :: (voice: Voice) -> float64 { return C.Soloud_getStreamPosition(voice.engine, voice.handle); }
get_info                 :: (voice: Voice, key: u32) -> float32 { return C.Soloud_getInfo(voice.engine, voice.handle, key); }

fade_volume              :: (voice: Voice, to: float32, seconds: float64) { C.Soloud_fadeVolume(voice.engine, voice.handle, to, seconds); }
fade_pan                 :: (voice: Voice, to: float32, seconds: float64) { C.Soloud_fadePan(voice.engine, voice.handle, to, seconds); }
fade_relative_play_speed :: (voice: Voice, to: float32, seconds: float64) { C.Soloud_fadeRelativePlaySpeed(voice.engine, voice.handle, to, seconds); }
oscillate_volume         :: (voice: Voice, from: float32, to: float32, seconds: float64) { C.Soloud_oscillateVolume(voice.engine, voice.handle, from, to, seconds); }
oscillate_pan            :: (voice: Voice, from: float32, to: float32, seconds: float64) { C.Soloud_oscillatePan(voice.engine, voice.handle, from, to, seconds); }
oscillate_relative_play_speed :: (voice: Voice, from: float32, to: float32, seconds: float64) { C.Soloud_oscillateRelativePlaySpeed(voice.engine, voice.handle, from, to, seconds); }
schedule_stop            :: (voice: Voice, seconds: float64) { C.Soloud_scheduleStop(voice.engine, voice.handle, seconds); }
schedule_pause           :: (voice: Voice, seconds: float64) { C.Soloud_schedulePause(voice.engine, voice.handle, seconds); }

// ---- Voice groups -------------------------------------------------------------------------------------------------

// Several voices controlled as one: every Voice procedure takes a group too, and applies to all its members. A group
// remembers only voices that are still playing.
Voice_Group :: struct {
    #as using voice: Voice;
}

// The zero handle if all groups are in use.
make_voice_group :: (engine: Soloud) -> Voice_Group {
    return .{voice = .{engine.ptr, C.Soloud_createVoiceGroup(engine.ptr)}};
}
destroy          :: (group: Voice_Group) -> Soloud_Error { return check(C.Soloud_destroyVoiceGroup(group.engine, group.handle)); }
add              :: (group: Voice_Group, voice: Voice) -> Soloud_Error { return check(C.Soloud_addVoiceToGroup(group.engine, group.handle, voice.handle)); }
is_empty         :: (group: Voice_Group) -> bool { return C.Soloud_isVoiceGroupEmpty(group.engine, group.handle) != 0; }

// ---- 3D -----------------------------------------------------------------------------------------------------------

// Upstream quirks at this commit, kept as they are: the distance gain applies twice, so the inverse model at ten times
// the minimum distance gives 0.01, not 0.1; and Doppler has its sign flipped, so a receding source rises in pitch.
// Negate velocities if you need physically correct Doppler.

// Applies everything set by the procedures below. Call it once per update, not after each.
update_3d_audio            :: (engine: Soloud) { C.Soloud_update3dAudio(engine.ptr); }
set_3d_sound_speed         :: (engine: Soloud, speed: float32) -> Soloud_Error { return check(C.Soloud_set3dSoundSpeed(engine.ptr, speed)); }
get_3d_sound_speed         :: (engine: Soloud) -> float32 { return C.Soloud_get3dSoundSpeed(engine.ptr); }

set_3d_listener :: (engine: Soloud, position: Vector3, at: Vector3, up: Vector3, velocity := Vector3.{}) {
    p, a, u, v := position, at, up, velocity;
    C.Soloud_set3dListenerParametersEx(engine.ptr, p.x, p.y, p.z, a.x, a.y, a.z, u.x, u.y, u.z, v.x, v.y, v.z);
}
set_3d_listener_position :: (engine: Soloud, p: Vector3) { C.Soloud_set3dListenerPosition(engine.ptr, p.x, p.y, p.z); }
set_3d_listener_at       :: (engine: Soloud, p: Vector3) { C.Soloud_set3dListenerAt(engine.ptr, p.x, p.y, p.z); }
set_3d_listener_up       :: (engine: Soloud, p: Vector3) { C.Soloud_set3dListenerUp(engine.ptr, p.x, p.y, p.z); }
set_3d_listener_velocity :: (engine: Soloud, p: Vector3) { C.Soloud_set3dListenerVelocity(engine.ptr, p.x, p.y, p.z); }

set_3d_source :: (voice: Voice, position: Vector3, velocity := Vector3.{}) {
    p, v := position, velocity;
    C.Soloud_set3dSourceParametersEx(voice.engine, voice.handle, p.x, p.y, p.z, v.x, v.y, v.z);
}
set_3d_source_position :: (voice: Voice, p: Vector3) { C.Soloud_set3dSourcePosition(voice.engine, voice.handle, p.x, p.y, p.z); }
set_3d_source_velocity :: (voice: Voice, p: Vector3) { C.Soloud_set3dSourceVelocity(voice.engine, voice.handle, p.x, p.y, p.z); }
set_3d_min_max_distance :: (voice: Voice, min_distance: float32, max_distance: float32) { C.Soloud_set3dSourceMinMaxDistance(voice.engine, voice.handle, min_distance, max_distance); }
set_3d_attenuation     :: (voice: Voice, model: Attenuation_Model, rolloff: float32) { C.Soloud_set3dSourceAttenuation(voice.engine, voice.handle, cast(u32) model, rolloff); }
set_3d_doppler_factor  :: (voice: Voice, factor: float32) { C.Soloud_set3dSourceDopplerFactor(voice.engine, voice.handle, factor); }

// ---- Filters ------------------------------------------------------------------------------------------------------

// What every filter shares. Filters are handles, like sources; release each with `destroy` after the voices using it.
Filter :: struct {
    ptr: *void;
}

Biquad_Filter     :: struct { #as using filter: Filter; }
Echo_Filter       :: struct { #as using filter: Filter; }
Lofi_Filter       :: struct { #as using filter: Filter; }
Flanger_Filter    :: struct { #as using filter: Filter; }
Freeverb_Filter   :: struct { #as using filter: Filter; }
Bassboost_Filter  :: struct { #as using filter: Filter; }
Robotize_Filter   :: struct { #as using filter: Filter; }
Waveshaper_Filter :: struct { #as using filter: Filter; }
Dc_Removal_Filter :: struct { #as using filter: Filter; }
Fft_Filter        :: struct { #as using filter: Filter; }
Duck_Filter       :: struct { #as using filter: Filter; }
Eq_Filter         :: struct { #as using filter: Filter; }

Filter_Param_Type :: enum u32 {
    FLOAT :: 0;
    INT   :: 1;
    BOOL  :: 2;
}

// As for sources, these use one type's entry point: the targets are virtual and every filter derives only from Filter.
destroy             :: (filter: Filter) { if filter.ptr C.BassboostFilter_destroy(filter.ptr); }
filter_param_count  :: (filter: Filter) -> s32 { return C.BassboostFilter_getParamCount(filter.ptr); }
filter_param_name   :: (filter: Filter, index: u32) -> string { return to_string(C.BassboostFilter_getParamName(filter.ptr, index)); }
filter_param_type   :: (filter: Filter, index: u32) -> Filter_Param_Type { return cast(Filter_Param_Type) C.BassboostFilter_getParamType(filter.ptr, index); }
filter_param_max    :: (filter: Filter, index: u32) -> float32 { return C.BassboostFilter_getParamMax(filter.ptr, index); }
filter_param_min    :: (filter: Filter, index: u32) -> float32 { return C.BassboostFilter_getParamMin(filter.ptr, index); }

Biquad_Type :: enum s32 {
    LOWPASS  :: 0;
    HIGHPASS :: 1;
    BANDPASS :: 2;
}

make_biquad :: (type: Biquad_Type, frequency: float32, resonance: float32 = 2) -> Biquad_Filter, Soloud_Error {
    f := Biquad_Filter.{filter = .{ptr = C.BiquadResonantFilter_create()}};
    return f, check(C.BiquadResonantFilter_setParams(f.ptr, cast(s32) type, frequency, resonance));
}
// `filter` is how much of the echo goes through a simple lowpass, 0 to 1.
make_echo :: (delay: float32, decay: float32 = 0.7, filter: float32 = 0) -> Echo_Filter, Soloud_Error {
    f := Echo_Filter.{filter = .{ptr = C.EchoFilter_create()}};
    return f, check(C.EchoFilter_setParamsEx(f.ptr, delay, decay, filter));
}
make_lofi :: (sample_rate: float32, bit_depth: float32) -> Lofi_Filter, Soloud_Error {
    f := Lofi_Filter.{filter = .{ptr = C.LofiFilter_create()}};
    return f, check(C.LofiFilter_setParams(f.ptr, sample_rate, bit_depth));
}
make_flanger :: (delay: float32 = 0.005, frequency: float32 = 10) -> Flanger_Filter, Soloud_Error {
    f := Flanger_Filter.{filter = .{ptr = C.FlangerFilter_create()}};
    return f, check(C.FlangerFilter_setParams(f.ptr, delay, frequency));
}
make_freeverb :: (freeze := false, room_size: float32 = 0.5, damp: float32 = 0.5, width: float32 = 1) -> Freeverb_Filter, Soloud_Error {
    f := Freeverb_Filter.{filter = .{ptr = C.FreeverbFilter_create()}};
    return f, check(C.FreeverbFilter_setParams(f.ptr, ifx freeze then 1.0 else 0.0, room_size, damp, width));
}
make_bassboost :: (boost: float32 = 2) -> Bassboost_Filter, Soloud_Error {
    f := Bassboost_Filter.{filter = .{ptr = C.BassboostFilter_create()}};
    return f, check(C.BassboostFilter_setParams(f.ptr, boost));
}
make_robotize :: (frequency: float32 = 30, wave := Wave_Shape.SQUARE) -> Robotize_Filter {
    f := Robotize_Filter.{filter = .{ptr = C.RobotizeFilter_create()}};
    C.RobotizeFilter_setParams(f.ptr, frequency, cast(s32) wave);
    return f;
}
make_waveshaper :: (amount: float32 = 0) -> Waveshaper_Filter, Soloud_Error {
    f := Waveshaper_Filter.{filter = .{ptr = C.WaveShaperFilter_create()}};
    return f, check(C.WaveShaperFilter_setParams(f.ptr, amount));
}
make_dc_removal :: (length: float32 = 0.1) -> Dc_Removal_Filter, Soloud_Error {
    f := Dc_Removal_Filter.{filter = .{ptr = C.DCRemovalFilter_create()}};
    return f, check(C.DCRemovalFilter_setParamsEx(f.ptr, length));
}
make_fft :: () -> Fft_Filter {
    return .{filter = .{ptr = C.FFTFilter_create()}};
}
// Ducks whatever it's on while `listen_to` is loud.
make_duck :: (engine: Soloud, listen_to: Voice, on_ramp: float32 = 0.1, off_ramp: float32 = 0.5, level: float32 = 0.1) -> Duck_Filter, Soloud_Error {
    f := Duck_Filter.{filter = .{ptr = C.soloud_shim_DuckFilter_create()}};
    return f, check(C.soloud_shim_DuckFilter_setParams(f.ptr, engine.ptr, listen_to.handle, on_ramp, off_ramp, level));
}
// An 8-band equalizer, each band 1 by default. Set a band's volume, 0 to 4, with `set_band`, band 1 to 8.
make_eq :: () -> Eq_Filter {
    return .{filter = .{ptr = C.soloud_shim_EqFilter_create()}};
}
set_band :: (eq: Eq_Filter, band: u32, volume: float32) -> Soloud_Error {
    return check(C.soloud_shim_EqFilter_setParam(eq.ptr, band, volume));
}

// Live parameters. Pass one of these or a plain number as `param`, as in
// set_filter_parameter(voice, 0, Biquad_Param.FREQUENCY, 500). Every filter's parameter 0 is its wet/dry mix.
Biquad_Param     :: enum u32 { WET :: 0; TYPE :: 1; FREQUENCY :: 2; RESONANCE :: 3; }
Echo_Param       :: enum u32 { WET :: 0; DELAY :: 1; DECAY :: 2; FILTER :: 3; }
Flanger_Param    :: enum u32 { WET :: 0; DELAY :: 1; FREQ :: 2; }
Freeverb_Param   :: enum u32 { WET :: 0; FREEZE :: 1; ROOMSIZE :: 2; DAMP :: 3; WIDTH :: 4; }
Lofi_Param       :: enum u32 { WET :: 0; SAMPLERATE :: 1; BITDEPTH :: 2; }
Bassboost_Param  :: enum u32 { WET :: 0; BOOST :: 1; }
Robotize_Param   :: enum u32 { WET :: 0; FREQ :: 1; WAVE :: 2; }
Waveshaper_Param :: enum u32 { WET :: 0; AMOUNT :: 1; }

// On a voice: the filters in its source's slots.
set_filter_parameter :: (voice: Voice, slot: u32, param: $E, value: float32) { C.Soloud_setFilterParameter(voice.engine, voice.handle, slot, cast(u32) param, value); }
get_filter_parameter :: (voice: Voice, slot: u32, param: $E) -> float32 { return C.Soloud_getFilterParameter(voice.engine, voice.handle, slot, cast(u32) param); }
fade_filter_parameter :: (voice: Voice, slot: u32, param: $E, to: float32, seconds: float64) { C.Soloud_fadeFilterParameter(voice.engine, voice.handle, slot, cast(u32) param, to, seconds); }
oscillate_filter_parameter :: (voice: Voice, slot: u32, param: $E, from: float32, to: float32, seconds: float64) { C.Soloud_oscillateFilterParameter(voice.engine, voice.handle, slot, cast(u32) param, from, to, seconds); }

// On the engine: filters over the whole mix, set with `set_global_filter`.
set_global_filter   :: (engine: Soloud, slot: u32, filter: Filter) { C.Soloud_setGlobalFilter(engine.ptr, slot, filter.ptr); }
clear_global_filter :: (engine: Soloud, slot: u32) { C.Soloud_setGlobalFilter(engine.ptr, slot, null); }
set_filter_parameter :: (engine: Soloud, slot: u32, param: $E, value: float32) { C.Soloud_setFilterParameter(engine.ptr, 0, slot, cast(u32) param, value); }
get_filter_parameter :: (engine: Soloud, slot: u32, param: $E) -> float32 { return C.Soloud_getFilterParameter(engine.ptr, 0, slot, cast(u32) param); }
fade_filter_parameter :: (engine: Soloud, slot: u32, param: $E, to: float32, seconds: float64) { C.Soloud_fadeFilterParameter(engine.ptr, 0, slot, cast(u32) param, to, seconds); }
oscillate_filter_parameter :: (engine: Soloud, slot: u32, param: $E, from: float32, to: float32, seconds: float64) { C.Soloud_oscillateFilterParameter(engine.ptr, 0, slot, cast(u32) param, from, to, seconds); }

#scope_file

check :: (result: s32) -> Soloud_Error {
    if result == 0 return .{};
    code := cast(Soloud_Code) result;
    return .{code, error_string(code)};
}

invalid_parameter :: () -> Soloud_Error {
    return check(cast(s32) Soloud_Code.INVALID_PARAMETER);
}

// SoLoud's lengths are 32-bit.
fits :: (count: int) -> bool {
    return count <= 0xffff_ffff;
}

view_256 :: (data: *float32) -> [] float32 {
    view: [] float32;
    view.data = data;
    view.count = 256;
    return view;
}
