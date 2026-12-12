// sherpa-onnx: offline speech recognition, streaming recognition, text to speech, voice activity detection, keyword
// spotting and speaker identification, running on onnxruntime with no network and no system packages.
//
// ```jai
// // Audio there and back through WAV bytes. The recognizers and voices work the same way, once you have a model.
// samples := float32.[0, 0.5, -0.5, 0.25];
// bytes, write_error := write_wave_to_memory(samples, 16000);
// defer array_free(bytes);
// assert(write_error == "");
//
// wave, read_error := read_wave_from_memory(bytes);
// defer close(*wave);
// assert(read_error == "");
// assert(wave.sample_rate == 16000 && wave.samples.count == 4);
// ```
//
// With a model (the README says where to get one):
//
// ```jai,no_run
// config, config_error := offline_config_from_folder("models/sherpa-onnx-zipformer-small-en-2023-06-26");
// assert(config_error == "", config_error);
// recognizer, error := open_recognizer(config);
// defer close(*recognizer);
// assert(error == "", error);
//
// wave:, error = read_wave("speech.wav");
// defer close(*wave);
// assert(error == "", error);
//
// text:, error = transcribe(recognizer, wave,, temp);
// assert(error == "", error);
// print("%\n", text);
// ```
//
// Memory: sherpa-onnx and onnxruntime allocate their own state with C++ `new` and `malloc`, not `context.allocator`, and
// there is no hook to change that. Everything this module hands you that isn't borrowed comes from `context.allocator`, so
// `,, temp` works on any call: free a slice or string with `array_free` or `free`, and a result struct with its `free_`
// procedure, which remembers the allocator. Error text is temporary, and needs no freeing.
//
// Lifetime: everything that holds a C resource has `close(*x)`. It zeroes the value, and is safe twice and on something
// that failed to open. Close streams before the recognizer they came from. Using a zero or closed value is an error, or
// an assertion where a procedure has no way to return one.
//
// Audio is mono `float32` from -1 to 1, at any sample rate from 1000 Hz to 1 MHz.
//
// Errors are the last return value, and empty on success. sherpa-onnx itself reports the details on stderr only, so this
// module checks what it can first, and names the file that's missing. A few configs make sherpa-onnx end the program
// rather than report a problem; those it knows of are errors here, and the README lists what's left.
//
// The raw C API is in [Sherpa_C], the only name it adds to a plain import. `x.handle` passes straight to it. Punctuation,
// audio tagging, diarization, denoising, source separation, language identification, forced alignment and diacritization
// are reachable there.

#load "raw.jai";

// The raw C API. `x.handle` passes straight to it.
// The same module as `#import "sherpa-onnx/c"`, where that can be found: see raw.jai.
Sherpa_C :: C;

#load "config.jai";

// The version of sherpa-onnx in the archive, such as "2.0.3". The text is static.
sherpa_version :: () -> string {
    return to_string(C.GetVersionStr());
} @UseResult

// The commit of sherpa-onnx in the archive. The text is static.
sherpa_git_sha1 :: () -> string {
    return to_string(C.GetGitSha1());
} @UseResult

// The version of onnxruntime that sherpa-onnx runs on, such as "1.28.2". The text is static. Named apart from the onnxruntime
// binding's `onnxruntime_version`, so the two modules import together.
sherpa_onnxruntime_version :: () -> string {
    return to_string(C.GetOnnxruntimeVersionStr());
} @UseResult

// ---- WAV files --------------------------------------------------------------------------------------------------

// Mono audio read from a WAV file. `samples` is borrowed from the wave, and lasts until [close].
Sherpa_Wave :: struct {
    samples: [] float32;
    sample_rate: int;
    handle: *C.Wave;
}

// Reads a WAV file (PCM or float), giving samples in the range -1 to 1. A file with several channels gives the first:
// see [read_wave_channels] for all of them. Release it with [close], which is safe even when this fails.
read_wave :: (path: string) -> Sherpa_Wave, error: string {
    p := C.ReadWave(temp_c_string(path));
    if !p return .{}, wave_read_problem("read_wave", path);
    return wave_from(p), "";
} @Opens

// Parses a whole WAV file that is already in memory. The wave doesn't keep `data`. Release it with [close].
read_wave_from_memory :: (data: [] u8) -> Sherpa_Wave, error: string {
    if data.count > S32_MAX return .{}, tprint("sherpa-onnx.read_wave_from_memory: % bytes is too many; the limit is %", data.count, S32_MAX);
    p := C.ReadWaveFromBinaryData(data.data, cast(s32) data.count);
    if !p return .{}, tprint("sherpa-onnx.read_wave_from_memory: these % bytes aren't a WAV file this can read", data.count);
    return wave_from(p), "";
} @Opens

// Frees what a [Sherpa_Wave] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (wave: *Sherpa_Wave) {
    if wave.handle C.FreeWave(wave.handle);
    wave.* = .{};
}

// Writes mono 16-bit PCM. Fails on a bad sample rate, or if the file can't be written.
write_wave :: (path: string, samples: [] float32, sample_rate: int) -> error: string {
    problem := audio_problem("write_wave", samples, sample_rate);
    if problem return problem;
    if !C.WriteWave(samples.data, cast(s32) samples.count, cast(s32) sample_rate, temp_c_string(path)) {
        return tprint("sherpa-onnx.write_wave: cannot write %", path);
    }
    return "";
}

// The bytes of a mono 16-bit PCM WAV file, from `context.allocator`; release them with `array_free`.
//
// ```jai
// samples := float32.[0, 0.5, -0.5];
// bytes, error := write_wave_to_memory(samples, 16000);
// defer array_free(bytes);
// assert(error == "" && bytes.count == 44 + 3 * 2);
//
// _, bad_rate := write_wave_to_memory(samples, 0,, temp);
// assert(bad_rate != "");
// ```
write_wave_to_memory :: (samples: [] float32, sample_rate: int) -> [] u8, error: string {
    empty: [] u8;
    problem := audio_problem("write_wave_to_memory", samples, sample_rate);
    if problem return empty, problem;
    out := NewArray(C.WaveFileSize(cast(s32) samples.count), u8);
    C.WriteWaveToBuffer(samples.data, cast(s32) samples.count, cast(s32) sample_rate, out.data);
    return out, "";
} @UseResult

// Audio with several channels, read from a WAV file. Each `channels[i]` is borrowed from the wave, and lasts until [close].
Multi_Channel_Wave :: struct {
    channels: [][] float32;
    sample_rate: int;
    handle: *C.MultiChannelWave;
    allocator: Allocator; // What `channels` came from, so [close] can run under any other.
}

// Reads every channel of a WAV file. The list of channels comes from `context.allocator` and the samples from C; [close]
// releases both, under any allocator, and is safe even when this fails.
read_wave_channels :: (path: string) -> Multi_Channel_Wave, error: string {
    p := C.ReadWaveMultiChannel(temp_c_string(path));
    if !p return .{}, wave_read_problem("read_wave_channels", path);
    wave: Multi_Channel_Wave;
    wave.handle = p;
    wave.sample_rate = p.sample_rate;
    wave.allocator = context.allocator;
    wave.channels = NewArray(p.num_channels, [] float32);
    for *wave.channels {
        it.data = p.samples[it_index];
        it.count = p.num_samples;
    }
    return wave, "";
} @Opens

// Frees what a [Multi_Channel_Wave] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (wave: *Multi_Channel_Wave) {
    if wave.handle {
        C.FreeMultiChannelWave(wave.handle);
        push_allocator(wave.allocator);
        array_free(wave.channels);
    }
    wave.* = .{};
}

// Writes 16-bit PCM with one entry of `channels` per channel. All must be the same length.
write_wave_channels :: (path: string, channels: [][] float32, sample_rate: int) -> error: string {
    if !channels.count return "sherpa-onnx.write_wave_channels: there are no channels to write";
    problem := audio_problem("write_wave_channels", channels[0], sample_rate);
    if problem return problem;
    if channels.count > S32_MAX return tprint("sherpa-onnx.write_wave_channels: % channels is too many", channels.count);
    pointers := NewArray(channels.count, *float32,, temp);
    for channels {
        if it.count != channels[0].count {
            return tprint("sherpa-onnx.write_wave_channels: channel % has % samples, and channel 0 has %", it_index, it.count, channels[0].count);
        }
        pointers[it_index] = it.data;
    }
    if !C.WriteWaveMultiChannel(pointers.data, cast(s32) channels[0].count, cast(s32) sample_rate, cast(s32) channels.count, temp_c_string(path)) {
        return tprint("sherpa-onnx.write_wave_channels: cannot write %", path);
    }
    return "";
}

// ---- Non-streaming recognition ----------------------------------------------------------------------------------

// Recognizes whole clips at once. Don't share a stream between threads; separate streams may be decoded on separate threads.
Offline_Recognizer :: struct {
    handle: *C.OfflineRecognizer;
}

// One clip on its way through a recognizer: [create_stream], one [accept_waveform], [decode], then [stream_result], with
// [close] at the end. Because it keeps track of whether it has its audio, feeding it takes a pointer.
Offline_Stream :: struct {
    handle: *C.OfflineStream;
    has_audio: bool;
}

// What was recognized in one stream. Release it with [free_result]. Members a model doesn't produce are empty.
Offline_Result :: struct {
    text: string;
    tokens: [] string;
    timestamps: [] float32; // Seconds; one per token.
    durations: [] float32; // Seconds; one per token, on models that give them.
    lang, emotion, event: string; // From SenseVoice.
    json: string; // All of the above, as upstream writes it.
    allocator: Allocator; // What all of it came from, so [free_result] can run under any other.
}

// Loads a non-streaming model. Fails naming the file if one the config mentions is missing. Pair it with [close], which
// is safe even when this fails.
open_recognizer :: (config: Offline_Recognizer_Config) -> Offline_Recognizer, error: string {
    problem := config_problem("open_recognizer", config);
    if !problem problem = decoding_problem("open_recognizer", config);
    if problem return .{}, problem;
    c := to_c(config);
    handle := C.CreateOfflineRecognizer(*c);
    if !handle return .{}, refused("open_recognizer");
    return .{ handle }, "";
} @Opens

// Frees the recognizer, and zeroes it. Safe twice, and on a zero or failed value. Close its streams first.
close :: (recognizer: *Offline_Recognizer) {
    if recognizer.handle C.DestroyOfflineRecognizer(recognizer.handle);
    recognizer.* = .{};
}

// Makes a stream for one clip. Pair it with [close]. Fails if `recognizer` isn't open.
create_stream :: (recognizer: Offline_Recognizer) -> Offline_Stream, error: string {
    if !recognizer.handle return .{}, not_open("create_stream", "Offline_Recognizer");
    handle := C.CreateOfflineStream(recognizer.handle);
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream";
    return .{ handle = handle }, "";
} @Opens

// A stream with extra hotwords, for models and decoding methods that support them. Hotwords that don't encode are skipped
// by sherpa-onnx with a line on stderr, and aren't an error here, since it doesn't report them.
create_stream :: (recognizer: Offline_Recognizer, hotwords: string) -> Offline_Stream, error: string {
    if !recognizer.handle return .{}, not_open("create_stream", "Offline_Recognizer");
    handle := C.CreateOfflineStreamWithHotwords(recognizer.handle, temp_c_string(hotwords));
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream with those hotwords";
    return .{ handle = handle }, "";
} @Opens

// Frees the stream, and zeroes it. Safe twice, and on a zero value.
close :: (stream: *Offline_Stream) {
    if stream.handle C.DestroyOfflineStream(stream.handle);
    stream.* = .{};
}

// Gives the stream its one clip, at any sample rate. Fails if the clip is under [OFFLINE_MIN_SECONDS], or if the stream
// already has one: make a new stream for each.
accept_waveform :: (stream: *Offline_Stream, samples: [] float32, sample_rate: int) -> error: string {
    if !stream.handle return not_open("accept_waveform", "Offline_Stream");
    if stream.has_audio return "sherpa-onnx.accept_waveform: this stream already has its clip; make a new one with create_stream";
    problem := audio_problem("accept_waveform", samples, sample_rate);
    if problem return problem;
    seconds := cast(float64) samples.count / cast(float64) sample_rate;
    if seconds < OFFLINE_MIN_SECONDS {
        return tprint("sherpa-onnx.accept_waveform: % samples at % Hz is too little audio; recognizers need at least % seconds", samples.count, sample_rate, OFFLINE_MIN_SECONDS);
    }
    C.AcceptWaveformOffline(stream.handle, cast(s32) sample_rate, samples.data, cast(s32) samples.count);
    stream.has_audio = true;
    return "";
}

// The shortest clip [accept_waveform] takes. Under about 0.09 seconds, a zipformer model throws an exception that sherpa-onnx
// doesn't catch, which ends the program. Other models weren't measured, so this leaves a margin; no word is this short.
OFFLINE_MIN_SECONDS :: 0.2;

// Recognizes the stream's clip; read the answer with [stream_result].
decode :: (recognizer: Offline_Recognizer, stream: Offline_Stream) -> error: string {
    if !recognizer.handle return not_open("decode", "Offline_Recognizer");
    if !stream.handle return not_open("decode", "Offline_Stream");
    if !stream.has_audio return "sherpa-onnx.decode: this stream has no audio; call accept_waveform first";
    C.DecodeOfflineStream(recognizer.handle, stream.handle);
    return "";
}

// Decodes several streams at once, in the recognizer's threads. An empty list does nothing.
//
// All the streams must have their audio, or none is decoded and the error says which didn't.
//
// With an int8 model, which the configs from folders prefer, clips decoded together can come out a little different from
// what each gives alone. With 32-bit floats (`prefer_int8 = false`) they don't.
decode :: (recognizer: Offline_Recognizer, streams: [] Offline_Stream) -> error: string {
    if !recognizer.handle return not_open("decode", "Offline_Recognizer");
    if !streams.count return "";
    if streams.count > S32_MAX return tprint("sherpa-onnx.decode: % streams is too many", streams.count);
    pointers := NewArray(streams.count, *C.OfflineStream,, temp);
    for streams {
        if !it.handle return tprint("sherpa-onnx.decode: stream % isn't open; get one from create_stream", it_index);
        if !it.has_audio return tprint("sherpa-onnx.decode: stream % has no audio; call accept_waveform first", it_index);
        pointers[it_index] = it.handle;
    }
    C.DecodeMultipleOfflineStreams(recognizer.handle, pointers.data, cast(s32) streams.count);
    return "";
}

// What was recognized in `stream`, from `context.allocator`; release it with [free_result].
stream_result :: (stream: Offline_Stream) -> Offline_Result, error: string {
    if !stream.handle return .{}, not_open("stream_result", "Offline_Stream");
    r := C.GetOfflineStreamResult(stream.handle);
    if !r return .{}, "sherpa-onnx.stream_result: sherpa-onnx has no result for this stream";
    defer C.DestroyOfflineRecognizerResult(r);
    out: Offline_Result;
    out.allocator = context.allocator;
    out.text = copy_text(r.text);
    out.tokens = copy_strings(r.tokens_arr, r.count);
    out.timestamps = copy_floats(r.timestamps, r.count);
    out.durations = copy_floats(r.durations, r.count);
    out.lang = copy_text(r.lang);
    out.emotion = copy_text(r.emotion);
    out.event = copy_text(r.event);
    out.json = copy_text(r.json);
    return out, "";
} @UseResult

// Frees an [Offline_Result] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_result :: (result: *Offline_Result) {
    if !result.allocator.proc return;
    push_allocator(result.allocator);
    free(result.text);
    free_strings(result.tokens);
    array_free(result.timestamps);
    array_free(result.durations);
    free(result.lang);
    free(result.emotion);
    free(result.event);
    free(result.json);
    result.* = .{};
}

// The whole job in one call: returns the text of `samples`, from `context.allocator`; release it with `free`.
transcribe :: (recognizer: Offline_Recognizer, samples: [] float32, sample_rate: int) -> string, error: string {
    stream, error := create_stream(recognizer);
    defer close(*stream);
    if error return "", error;
    error = accept_waveform(*stream, samples, sample_rate);
    if error return "", error;
    error = decode(recognizer, stream);
    if error return "", error;
    r := C.GetOfflineStreamResult(stream.handle);
    if !r return "", "sherpa-onnx.transcribe: sherpa-onnx has no result for this clip";
    defer C.DestroyOfflineRecognizerResult(r);
    return copy_text(r.text), "";
}

// The same, for a whole wave.
transcribe :: (recognizer: Offline_Recognizer, wave: Sherpa_Wave) -> string, error: string {
    text, error := transcribe(recognizer, wave.samples, wave.sample_rate);
    return text, error;
}

// ---- Streaming recognition --------------------------------------------------------------------------------------

// Recognizes audio as it arrives.
Online_Recognizer :: struct {
    handle: *C.OnlineRecognizer;
}

// A stream of audio being fed to a recognizer, keyword spotter or speaker embedding extractor.
Online_Stream :: struct {
    handle: *C.OnlineStream;
}

// The text so far. Release it with [free_result].
Online_Result :: struct {
    text: string;
    tokens: [] string;
    timestamps: [] float32;
    json: string;
    allocator: Allocator; // What all of it came from, so [free_result] can run under any other.
}

// Loads a streaming model. Fails naming the file if one the config mentions is missing. Pair it with [close], which is
// safe even when this fails.
open_recognizer :: (config: Online_Recognizer_Config) -> Online_Recognizer, error: string {
    problem := config_problem("open_recognizer", config);
    if !problem problem = decoding_problem("open_recognizer", config);
    if problem return .{}, problem;
    c := to_c(config);
    handle := C.CreateOnlineRecognizer(*c);
    if !handle return .{}, refused("open_recognizer");
    return .{ handle }, "";
} @Opens

// Frees the recognizer, and zeroes it. Safe twice, and on a zero or failed value. Close its streams first.
close :: (recognizer: *Online_Recognizer) {
    if recognizer.handle C.DestroyOnlineRecognizer(recognizer.handle);
    recognizer.* = .{};
}

// Makes a stream. Pair it with [close]. Fails if `recognizer` isn't open.
create_stream :: (recognizer: Online_Recognizer) -> Online_Stream, error: string {
    if !recognizer.handle return .{}, not_open("create_stream", "Online_Recognizer");
    handle := C.CreateOnlineStream(recognizer.handle);
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream";
    return .{ handle }, "";
} @Opens

// A stream with extra hotwords. Hotwords that don't encode are skipped by sherpa-onnx with a line on stderr, and aren't an
// error here, since it doesn't report them.
create_stream :: (recognizer: Online_Recognizer, hotwords: string) -> Online_Stream, error: string {
    if !recognizer.handle return .{}, not_open("create_stream", "Online_Recognizer");
    handle := C.CreateOnlineStreamWithHotwords(recognizer.handle, temp_c_string(hotwords));
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream with those hotwords";
    return .{ handle }, "";
} @Opens

// Frees the stream, and zeroes it. Safe twice, and on a zero value.
close :: (stream: *Online_Stream) {
    if stream.handle C.DestroyOnlineStream(stream.handle);
    stream.* = .{};
}

// Adds audio to the stream, at any sample rate, in pieces of any size.
accept_waveform :: (stream: Online_Stream, samples: [] float32, sample_rate: int) -> error: string {
    if !stream.handle return not_open("accept_waveform", "Online_Stream");
    problem := audio_problem("accept_waveform", samples, sample_rate);
    if problem return problem;
    C.OnlineStreamAcceptWaveform(stream.handle, cast(s32) sample_rate, samples.data, cast(s32) samples.count);
    return "";
}

// Feeds in silence. Streaming models need a little before speech that starts right away, or its first words can be lost:
// upstream's own programs lead with 0.5 seconds. Timestamps then count from the start of the silence.
accept_silence :: (stream: Online_Stream, sample_rate: int, seconds: float32 = 0.5) -> error: string {
    if !stream.handle return not_open("accept_silence", "Online_Stream");
    remaining := cast(int) (cast(float64) sample_rate * seconds);
    silence: [4096] float32;
    while remaining > 0 {
        piece: [] float32 = silence;
        piece.count = min(piece.count, remaining);
        error := accept_waveform(stream, piece, sample_rate);
        if error return error;
        remaining -= piece.count;
    }
    return "";
}

// Tells the stream no more audio is coming, so that the tail of it gets decoded. Models look ahead, so without some
// silence after it the last word can come out cut short: this feeds in `tail_seconds` of it first, as upstream's own
// programs do. Pass 0 if your audio already ends in silence.
input_finished :: (stream: Online_Stream, sample_rate: int, tail_seconds: float32 = 0.8) -> error: string {
    error := accept_silence(stream, sample_rate, tail_seconds);
    if error return error;
    C.OnlineStreamInputFinished(stream.handle);
    return "";
}

// True when the stream has enough audio buffered for [decode]. Asserts on a value that isn't open.
is_ready :: (recognizer: Online_Recognizer, stream: Online_Stream) -> bool {
    if !both_open(recognizer.handle, stream.handle, "is_ready") return false;
    return C.IsOnlineStreamReady(recognizer.handle, stream.handle) != 0;
} @UseResult

// Decodes one step's worth of the stream's audio; [decode_ready] does all of it. Does nothing unless [is_ready].
decode :: (recognizer: Online_Recognizer, stream: Online_Stream) -> error: string {
    if !recognizer.handle return not_open("decode", "Online_Recognizer");
    if !stream.handle return not_open("decode", "Online_Stream");
    if C.IsOnlineStreamReady(recognizer.handle, stream.handle) C.DecodeOnlineStream(recognizer.handle, stream.handle);
    return "";
}

// Decodes one step of several streams at once, skipping any that aren't ready. An empty list does nothing.
//
// With an int8 model, which the configs from folders prefer, streams decoded together can come out different from what
// each gives alone, and even lose words. With 32-bit floats (`prefer_int8 = false`) they don't.
decode :: (recognizer: Online_Recognizer, streams: [] Online_Stream) -> error: string {
    if !recognizer.handle return not_open("decode", "Online_Recognizer");
    if streams.count > S32_MAX return tprint("sherpa-onnx.decode: % streams is too many", streams.count);
    pointers := NewArray(streams.count, *C.OnlineStream,, temp);
    ready := 0;
    for streams {
        if !it.handle return tprint("sherpa-onnx.decode: stream % isn't open; get one from create_stream", it_index);
        if C.IsOnlineStreamReady(recognizer.handle, it.handle) {
            pointers[ready] = it.handle;
            ready += 1;
        }
    }
    if ready C.DecodeMultipleOnlineStreams(recognizer.handle, pointers.data, cast(s32) ready);
    return "";
}

// Decodes everything the stream has buffered.
decode_ready :: (recognizer: Online_Recognizer, stream: Online_Stream) -> error: string {
    if !recognizer.handle return not_open("decode_ready", "Online_Recognizer");
    if !stream.handle return not_open("decode_ready", "Online_Stream");
    while C.IsOnlineStreamReady(recognizer.handle, stream.handle) C.DecodeOnlineStream(recognizer.handle, stream.handle);
    return "";
}

// The text so far, from `context.allocator`; release it with [free_result].
stream_result :: (recognizer: Online_Recognizer, stream: Online_Stream) -> Online_Result, error: string {
    if !recognizer.handle return .{}, not_open("stream_result", "Online_Recognizer");
    if !stream.handle return .{}, not_open("stream_result", "Online_Stream");
    r := C.GetOnlineStreamResult(recognizer.handle, stream.handle);
    if !r return .{}, "sherpa-onnx.stream_result: sherpa-onnx has no result for this stream";
    defer C.DestroyOnlineRecognizerResult(r);
    out: Online_Result;
    out.allocator = context.allocator;
    out.text = copy_text(r.text);
    out.tokens = copy_strings(r.tokens_arr, r.count);
    out.timestamps = copy_floats(r.timestamps, r.count);
    out.json = copy_text(r.json);
    return out, "";
} @UseResult

// Frees an [Online_Result] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_result :: (result: *Online_Result) {
    if !result.allocator.proc return;
    push_allocator(result.allocator);
    free(result.text);
    free_strings(result.tokens);
    array_free(result.timestamps);
    free(result.json);
    result.* = .{};
}

// True when an utterance has ended, by the endpoint rules in the config. [reset] the stream to begin the next. Asserts
// on a value that isn't open.
is_endpoint :: (recognizer: Online_Recognizer, stream: Online_Stream) -> bool {
    if !both_open(recognizer.handle, stream.handle, "is_endpoint") return false;
    return C.OnlineStreamIsEndpoint(recognizer.handle, stream.handle) != 0;
} @UseResult

// Clears the stream's text, to begin the next utterance. Asserts on a value that isn't open.
reset :: (recognizer: Online_Recognizer, stream: Online_Stream) {
    if !both_open(recognizer.handle, stream.handle, "reset") return;
    C.OnlineStreamReset(recognizer.handle, stream.handle);
}

// Feeds `samples` through a new stream in chunks, as live audio would arrive, and calls `on_text` whenever the text
// changes. `is_final` is true for the last call of each utterance, after which the text starts afresh. `text` lasts until
// the call returns. Returns the whole text, from `context.allocator`; release it with `free`.
transcribe_streaming :: (recognizer: Online_Recognizer, samples: [] float32, sample_rate: int, user: *$T, on_text: (user: *T, text: string, is_final: bool), chunk_seconds: float32 = 0.1) -> string, error: string {
    stream, error := create_stream(recognizer);
    defer close(*stream);
    if error return "", error;
    error = accept_silence(stream, sample_rate);
    if error return "", error;

    finished: String_Builder;
    finished.allocator = context.allocator;
    defer free_buffers(*finished);
    current := "";
    defer free(current);

    utterance_done :: (text: string) #expand {
        on_text(user, text, true);
        if text {
            if builder_string_length(*finished) append(*finished, " ");
            append(*finished, text);
        }
    }

    chunk := cast(int) (cast(float64) sample_rate * chunk_seconds);
    if chunk < 1 chunk = 1;
    at := 0;
    while at < samples.count {
        view: [] float32;
        view.data = samples.data + at;
        view.count = min(chunk, samples.count - at);
        error = accept_waveform(stream, view, sample_rate);
        if error return "", error;
        at += view.count;
        decode_ready(recognizer, stream);

        r := C.GetOnlineStreamResult(recognizer.handle, stream.handle);
        text := ifx r then to_string(r.text) else "";
        if is_endpoint(recognizer, stream) {
            utterance_done(text);
            free(current);
            current = "";
            reset(recognizer, stream);
        } else if text != current {
            on_text(user, text, false);
            free(current);
            current = copy_string(text);
        }
        if r C.DestroyOnlineRecognizerResult(r);
    }
    error = input_finished(stream, sample_rate);
    if error return "", error;
    decode_ready(recognizer, stream);

    r := C.GetOnlineStreamResult(recognizer.handle, stream.handle);
    utterance_done(ifx r then to_string(r.text) else "");
    if r C.DestroyOnlineRecognizerResult(r);
    return builder_to_string(*finished), "";
}

// ---- Keyword spotting -------------------------------------------------------------------------------------------

// Listens for a set list of keywords.
Keyword_Spotter :: struct {
    handle: *C.KeywordSpotter;
}

// A detected keyword. Release it with [free_result]. `keyword` is empty when none has been detected.
//
// `timestamps` are not times in your audio. They count from the last [reset], or the stream's start, and any silence you
// added counts. sherpa-onnx also resets by itself after 1.5 seconds of silence, and doesn't say so.
Keyword_Result :: struct {
    keyword: string;
    tokens: [] string;
    timestamps: [] float32;
    start_time: float32;
    json: string;
    allocator: Allocator; // What all of it came from, so [free_result] can run under any other.
}

// Loads a keyword model. Fails naming the file if one the config mentions is missing, or if there are no keywords. Pair
// it with [close], which is safe even when this fails.
open_keyword_spotter :: (config: Keyword_Spotter_Config) -> Keyword_Spotter, error: string {
    problem := config_problem("open_keyword_spotter", config);
    if problem return .{}, problem;
    if !config.keywords_file && !config.keywords_buf {
        return .{}, "sherpa-onnx.open_keyword_spotter: no keywords; set keywords_file or keywords_buf";
    }
    c := to_c(config);
    handle := C.CreateKeywordSpotter(*c);
    if !handle return .{}, refused("open_keyword_spotter");
    return .{ handle }, "";
} @Opens

// Frees the spotter, and zeroes it. Safe twice, and on a zero or failed value. Close its streams first.
close :: (spotter: *Keyword_Spotter) {
    if spotter.handle C.DestroyKeywordSpotter(spotter.handle);
    spotter.* = .{};
}

// Makes a stream listening for the spotter's keywords. Pair it with [close]. Fails if `spotter` isn't open.
create_stream :: (spotter: Keyword_Spotter) -> Online_Stream, error: string {
    if !spotter.handle return .{}, not_open("create_stream", "Keyword_Spotter");
    handle := C.CreateKeywordStream(spotter.handle);
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream";
    return .{ handle }, "";
} @Opens

// A stream that also listens for `keywords`, given in the keywords-file format with `/` between entries. Keywords that
// don't encode are skipped by sherpa-onnx with a line on stderr, and aren't an error here, since it doesn't report them.
create_stream :: (spotter: Keyword_Spotter, keywords: string) -> Online_Stream, error: string {
    if !spotter.handle return .{}, not_open("create_stream", "Keyword_Spotter");
    handle := C.CreateKeywordStreamWithKeywords(spotter.handle, temp_c_string(keywords));
    if !handle return .{}, "sherpa-onnx.create_stream: sherpa-onnx couldn't make a stream with those keywords";
    return .{ handle }, "";
} @Opens

// True when the stream has enough audio buffered for [decode]. Asserts on a value that isn't open.
is_ready :: (spotter: Keyword_Spotter, stream: Online_Stream) -> bool {
    if !both_open(spotter.handle, stream.handle, "is_ready") return false;
    return C.IsKeywordStreamReady(spotter.handle, stream.handle) != 0;
} @UseResult

// Decodes one step's worth of the stream's audio. Does nothing unless [is_ready].
decode :: (spotter: Keyword_Spotter, stream: Online_Stream) -> error: string {
    if !spotter.handle return not_open("decode", "Keyword_Spotter");
    if !stream.handle return not_open("decode", "Online_Stream");
    if C.IsKeywordStreamReady(spotter.handle, stream.handle) C.DecodeKeywordStream(spotter.handle, stream.handle);
    return "";
}

// What the stream has detected, from `context.allocator`; release it with [free_result].
stream_result :: (spotter: Keyword_Spotter, stream: Online_Stream) -> Keyword_Result, error: string {
    if !spotter.handle return .{}, not_open("stream_result", "Keyword_Spotter");
    if !stream.handle return .{}, not_open("stream_result", "Online_Stream");
    r := C.GetKeywordResult(spotter.handle, stream.handle);
    if !r return .{}, "sherpa-onnx.stream_result: sherpa-onnx has no result for this stream";
    defer C.DestroyKeywordResult(r);
    out: Keyword_Result;
    out.allocator = context.allocator;
    out.keyword = copy_text(r.keyword);
    out.tokens = copy_strings(r.tokens_arr, r.count);
    out.timestamps = copy_floats(r.timestamps, r.count);
    out.start_time = r.start_time;
    out.json = copy_text(r.json);
    return out, "";
} @UseResult

// Frees a [Keyword_Result] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_result :: (result: *Keyword_Result) {
    if !result.allocator.proc return;
    push_allocator(result.allocator);
    free(result.keyword);
    free_strings(result.tokens);
    array_free(result.timestamps);
    free(result.json);
    result.* = .{};
}

// Call this after each detection: the spotter holds on to a keyword until it is reset. Asserts on a value that isn't open.
reset :: (spotter: Keyword_Spotter, stream: Online_Stream) {
    if !both_open(spotter.handle, stream.handle, "reset") return;
    C.ResetKeywordStream(spotter.handle, stream.handle);
}

// Runs `samples` through a new stream and calls `on_keyword` for each detection, on this thread. `found` lasts until the
// call returns. Returns how many there were.
spot_keywords :: (spotter: Keyword_Spotter, samples: [] float32, sample_rate: int, user: *$T, on_keyword: (user: *T, found: Keyword_Result), keywords := "") -> count: int, error: string {
    stream: Online_Stream;
    error: string;
    if keywords stream, error = create_stream(spotter, keywords);
    else stream, error = create_stream(spotter);
    defer close(*stream);
    if error return 0, error;

    count := 0;
    pump :: () #expand {
        while is_ready(spotter, stream) {
            decode(spotter, stream);
            found := stream_result(spotter, stream);
            defer free_result(*found);
            if found.keyword {
                count += 1;
                on_keyword(user, found);
                reset(spotter, stream);
            }
        }
    }

    error = accept_silence(stream, sample_rate);
    if error return 0, error;
    error = accept_waveform(stream, samples, sample_rate);
    if error return 0, error;
    pump();
    error = input_finished(stream, sample_rate); // The silence lets a keyword at the very end finish.
    if error return count, error;
    pump();
    return count, "";
}

// ---- Voice activity detection -----------------------------------------------------------------------------------

// Finds the stretches of speech in audio.
Vad :: struct {
    handle: *C.VoiceActivityDetector;
    window_size: int;
}

// A stretch of speech. Release it with [free_segment]. `start` is in samples from the beginning of the audio.
Speech_Segment :: struct {
    start: int;
    samples: [] float32;
    allocator: Allocator; // What `samples` came from, so [free_segment] can run under any other.
}

// Loads a voice activity model. Fails naming the file if it is missing. `buffer_seconds` bounds how much audio may be
// pending: keep it longer than `max_speech_duration`. Pair it with [close], which is safe even when this fails.
//
// Silero runs at 16000 Hz only. A `window_size` the model doesn't support makes sherpa-onnx end the program, so leave it
// 0 unless you know the model's.
open_vad :: (config: Vad_Config, buffer_seconds: float32 = 60) -> Vad, error: string {
    problem := config_problem("open_vad", config);
    if problem return .{}, problem;
    using_ten := config.ten_vad.model.count > 0;
    window_size := ifx using_ten then config.ten_vad.window_size else config.silero_vad.window_size;
    if window_size < 0 return .{}, tprint("sherpa-onnx.open_vad: window_size must not be negative, not %", window_size);
    if !window_size window_size = ifx using_ten then 256 else 512;
    if !using_ten && config.sample_rate != 16000 {
        return .{}, tprint("sherpa-onnx.open_vad: Silero runs at 16000 Hz, not %; see open_resampler", config.sample_rate);
    }
    if using_ten && config.sample_rate <= 0 return .{}, tprint("sherpa-onnx.open_vad: sample rate must be positive, not %", config.sample_rate);
    if buffer_seconds <= 0 return .{}, tprint("sherpa-onnx.open_vad: buffer_seconds must be positive, not %", buffer_seconds);

    c := to_c(config);
    handle := C.CreateVoiceActivityDetector(*c, buffer_seconds);
    if !handle return .{}, refused("open_vad");
    return .{ handle, window_size }, "";
} @Opens

// Frees the detector, and zeroes it. Safe twice, and on a zero or failed value.
close :: (vad: *Vad) {
    if vad.handle C.DestroyVoiceActivityDetector(vad.handle);
    vad.* = .{};
}

// Adds audio, at the config's sample rate, in any size of chunk. (The C function asks for one window at a time, since it
// only reports one decision per call. This takes care of that.)
accept_waveform :: (vad: Vad, samples: [] float32) -> error: string {
    if !vad.handle return not_open("accept_waveform", "Vad");
    at := 0;
    while at < samples.count {
        n := min(vad.window_size, samples.count - at);
        C.VoiceActivityDetectorAcceptWaveform(vad.handle, samples.data + at, cast(s32) n);
        at += n;
    }
    return "";
}

// True while speech is going on at the point the audio has reached. Asserts on a value that isn't open.
is_speech :: (vad: Vad) -> bool {
    if !is_open(vad.handle, "is_speech") return false;
    return C.VoiceActivityDetectorDetected(vad.handle) != 0;
} @UseResult

// Treats the end of the audio so far as the end of any speech in progress. Asserts on a value that isn't open.
flush :: (vad: Vad) {
    if !is_open(vad.handle, "flush") return;
    C.VoiceActivityDetectorFlush(vad.handle);
}

// Clears all state, for unrelated audio. Asserts on a value that isn't open.
reset :: (vad: Vad) {
    if !is_open(vad.handle, "reset") return;
    C.VoiceActivityDetectorReset(vad.handle);
}

// Takes the oldest finished segment, if there is one, from `context.allocator`; release it with [free_segment]. Asserts
// on a value that isn't open.
next_segment :: (vad: Vad) -> Speech_Segment, found: bool {
    if !is_open(vad.handle, "next_segment") return .{}, false;
    if C.VoiceActivityDetectorEmpty(vad.handle) != 0 return .{}, false;
    p := C.VoiceActivityDetectorFront(vad.handle);
    defer C.VoiceActivityDetectorPop(vad.handle);
    if !p return .{}, false;
    defer C.DestroySpeechSegment(p);
    out: Speech_Segment;
    out.start = p.start;
    out.samples = copy_floats(p.samples, p.n);
    out.allocator = context.allocator;
    return out, true;
}

// Frees a [Speech_Segment] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_segment :: (segment: *Speech_Segment) {
    if !segment.allocator.proc return;
    push_allocator(segment.allocator);
    array_free(segment.samples);
    segment.* = .{};
}

// Frees a list from [find_speech], with each of its segments, and zeroes it. Safe twice, and on an empty list.
free_segments :: (segments: *[] Speech_Segment) {
    if !segments.count return;
    allocator := segments.*[0].allocator;
    for *segments.* free_segment(it);
    push_allocator(allocator);
    array_free(segments.*);
    segments.* = .{};
}

// The whole job in one call: all the speech in `samples`, from `context.allocator`; release it with [free_segments].
// Leaves the detector reset.
find_speech :: (vad: Vad, samples: [] float32) -> [] Speech_Segment, error: string {
    empty: [] Speech_Segment;
    error := accept_waveform(vad, samples);
    if error return empty, error;
    flush(vad);
    found: [..] Speech_Segment;
    while true {
        segment, ok := next_segment(vad);
        if !ok break;
        array_add(*found, segment);
    }
    reset(vad);
    return found, "";
}

// ---- Text to speech ---------------------------------------------------------------------------------------------

// A loaded voice.
Tts :: struct {
    handle: *C.OfflineTts;
}

// Generated speech. `samples` is borrowed from the audio, and lasts until [close].
Sherpa_Audio :: struct {
    samples: [] float32;
    sample_rate: int;
    handle: *C.GeneratedAudio;
}

// How to speak.
Tts_Options :: struct {
    speaker: int; // For models with several voices; see [num_speakers].
    speed: float32 = 1;
    silence_scale: float32 = 0.2;
    reference_audio: [] float32; // For zero-shot models such as ZipVoice and Pocket.
    reference_sample_rate: int;
    reference_text: string;
    num_steps: int; // Diffusion steps, on models that use them; 0 means the model's default.
    extra: string; // A JSON object of model-specific options.
}

// Loads a voice. Fails naming the file if one the config mentions is missing. Pair it with [close], which is safe even
// when this fails.
open_tts :: (config: Tts_Config) -> Tts, error: string {
    problem := config_problem("open_tts", config);
    if problem return .{}, problem;
    c := to_c(config);
    handle := C.CreateOfflineTts(*c);
    if !handle return .{}, refused("open_tts");
    return .{ handle }, "";
} @Opens

// Frees the voice, and zeroes it. Safe twice, and on a zero or failed value.
close :: (tts: *Tts) {
    if tts.handle C.DestroyOfflineTts(tts.handle);
    tts.* = .{};
}

// The rate of the audio this voice makes. Asserts on a value that isn't open.
sample_rate :: (tts: Tts) -> int {
    if !is_open(tts.handle, "sample_rate") return 0;
    return C.OfflineTtsSampleRate(tts.handle);
} @UseResult

// How many voices this model has. Asserts on a value that isn't open.
num_speakers :: (tts: Tts) -> int {
    if !is_open(tts.handle, "num_speakers") return 0;
    return C.OfflineTtsNumSpeakers(tts.handle);
} @UseResult

// Speaks `text` and returns all of it at once. `error` is non-empty if nothing was generated. Release the audio with
// [close], which is safe even when this fails.
generate :: (tts: Tts, text: string, options := Tts_Options.{}) -> Sherpa_Audio, error: string {
    c, problem := options_to_c(tts, options);
    if problem return .{}, problem;
    audio, error := audio_from(C.OfflineTtsGenerateWithConfig(tts.handle, temp_c_string(text), *c, null, null));
    return audio, error;
} @Opens

// As above, also handing over audio as it is generated, for playing it while the rest is computed. `on_chunk` is called
// on this thread with each new piece and the fraction done so far; return false to stop early, which keeps what was made
// so far. `chunk` lasts until the call returns.
generate :: (tts: Tts, text: string, user: *$T, on_chunk: (user: *T, chunk: [] float32, progress: float32) -> keep_going : bool, options := Tts_Options.{}) -> Sherpa_Audio, error: string {
    Thunk :: struct {
        user: *T;
        call: type_of(on_chunk); // Not `on_chunk`: the official compiler takes the name in type_of for the member itself.
        caller: *#Context;
    }
    thunk := Thunk.{ user, on_chunk, *context };
    trampoline :: (samples: *float32, n: s32, progress: float32, arg: *void) -> s32 #c_call {
        t := cast(*Thunk) arg;
        keep_going := true;
        push_context t.caller.* {
            view: [] float32;
            view.data = samples;
            view.count = n;
            keep_going = t.call(t.user, view, progress);
        }
        return ifx keep_going then cast(s32) 1 else 0;
    }
    c, problem := options_to_c(tts, options);
    if problem return .{}, problem;
    audio, error := audio_from(C.OfflineTtsGenerateWithConfig(tts.handle, temp_c_string(text), *c, trampoline, *thunk));
    return audio, error;
} @Opens

// Frees what a [Sherpa_Audio] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (audio: *Sherpa_Audio) {
    if audio.handle C.DestroyOfflineTtsGeneratedAudio(audio.handle);
    audio.* = .{};
}

// ---- Speaker identification -------------------------------------------------------------------------------------

// Turns a voice into a vector, to compare with others.
Speaker_Embedding_Extractor :: struct {
    handle: *C.SpeakerEmbeddingExtractor;
}

// Loads a speaker model. Fails naming the file if it is missing. Pair it with [close], which is safe even when this fails.
open_speaker_embedding_extractor :: (config: Speaker_Embedding_Config) -> Speaker_Embedding_Extractor, error: string {
    problem := config_problem("open_speaker_embedding_extractor", config);
    if problem return .{}, problem;
    c: C.SpeakerEmbeddingExtractorConfig;
    fill(*c, config);
    handle := C.CreateSpeakerEmbeddingExtractor(*c);
    if !handle return .{}, refused("open_speaker_embedding_extractor");
    return .{ handle }, "";
} @Opens

// Frees the extractor, and zeroes it. Safe twice, and on a zero or failed value.
close :: (extractor: *Speaker_Embedding_Extractor) {
    if extractor.handle C.DestroySpeakerEmbeddingExtractor(extractor.handle);
    extractor.* = .{};
}

// The length of the embeddings this model produces. Asserts on a value that isn't open.
dimension :: (extractor: Speaker_Embedding_Extractor) -> int {
    if !is_open(extractor.handle, "dimension") return 0;
    return C.SpeakerEmbeddingExtractorDim(extractor.handle);
} @UseResult

// A vector describing the voice in `samples`, from `context.allocator`; release it with `array_free`. Fails if there's
// too little audio.
compute_embedding :: (extractor: Speaker_Embedding_Extractor, samples: [] float32, sample_rate: int) -> [] float32, error: string {
    empty: [] float32;
    if !extractor.handle return empty, not_open("compute_embedding", "Speaker_Embedding_Extractor");
    stream := Online_Stream.{ C.SpeakerEmbeddingExtractorCreateStream(extractor.handle) };
    defer close(*stream);
    if !stream.handle return empty, "sherpa-onnx.compute_embedding: sherpa-onnx couldn't make a stream";
    error := accept_waveform(stream, samples, sample_rate);
    if error return empty, error;
    error = input_finished(stream, sample_rate, tail_seconds = 0);
    if error return empty, error;
    if C.SpeakerEmbeddingExtractorIsReady(extractor.handle, stream.handle) == 0 {
        return empty, tprint("sherpa-onnx.compute_embedding: % samples at % Hz is too little audio", samples.count, sample_rate);
    }
    v := C.SpeakerEmbeddingExtractorComputeEmbedding(extractor.handle, stream.handle);
    if !v return empty, "sherpa-onnx.compute_embedding: sherpa-onnx computed no embedding";
    defer C.SpeakerEmbeddingExtractorDestroyEmbedding(v);
    return copy_floats(v, C.SpeakerEmbeddingExtractorDim(extractor.handle)), "";
} @UseResult

// A set of enrolled voices to search and verify against.
//
// ```jai
// manager, error := open_speaker_manager(2);
// defer close(*manager);
// assert(error == "");
//
// alice := float32.[1, 0];
// assert(add_speaker(manager, "alice", alice) == "");
//
// close_to_alice := float32.[0.9, 0.1];
// name:, error = search_speaker(manager, close_to_alice);
// defer free(name);
// assert(error == "" && name == "alice");
// ```
Speaker_Manager :: struct {
    handle: *C.SpeakerEmbeddingManager;
    dimension: int;
}

// Makes an empty set of voices, for embeddings of length `dimension`: see [dimension]. Pair it with [close], which is safe
// even when this fails.
open_speaker_manager :: (dimension: int) -> Speaker_Manager, error: string {
    if dimension <= 0 || dimension > S32_MAX return .{}, tprint("sherpa-onnx.open_speaker_manager: dimension must be positive, not %", dimension);
    handle := C.CreateSpeakerEmbeddingManager(cast(s32) dimension);
    if !handle return .{}, tprint("sherpa-onnx.open_speaker_manager: cannot make one of dimension %", dimension);
    return .{ handle, dimension }, "";
} @Opens

// Frees the set, and zeroes it. Safe twice, and on a zero or failed value.
close :: (manager: *Speaker_Manager) {
    if manager.handle C.DestroySpeakerEmbeddingManager(manager.handle);
    manager.* = .{};
}

// Enrolls a voice. Fails if the name is already taken or the embedding has the wrong length.
add_speaker :: (manager: Speaker_Manager, name: string, embedding: [] float32) -> error: string {
    problem := embedding_problem("add_speaker", manager, embedding);
    if problem return problem;
    if !C.SpeakerEmbeddingManagerAdd(manager.handle, temp_c_string(name), embedding.data) {
        return tprint("sherpa-onnx.add_speaker: the name \"%\" is already taken", name);
    }
    return "";
}

// Enrolls a voice from several embeddings of it; they are averaged. Each must have the manager's length.
add_speaker :: (manager: Speaker_Manager, name: string, embeddings: [][] float32) -> error: string {
    if !manager.handle return not_open("add_speaker", "Speaker_Manager");
    if !embeddings.count return "sherpa-onnx.add_speaker: there are no embeddings to enroll";
    if embeddings.count > S32_MAX return tprint("sherpa-onnx.add_speaker: % embeddings is too many", embeddings.count);
    flat := NewArray(embeddings.count * manager.dimension, float32,, temp);
    for embeddings {
        problem := embedding_problem("add_speaker", manager, it);
        if problem return problem;
        memcpy(flat.data + it_index * manager.dimension, it.data, manager.dimension * size_of(float32));
    }
    if !C.SpeakerEmbeddingManagerAddListFlattened(manager.handle, temp_c_string(name), flat.data, cast(s32) embeddings.count) {
        return tprint("sherpa-onnx.add_speaker: the name \"%\" is already taken", name);
    }
    return "";
}

// Forgets a voice. Returns false if no voice has that name. Asserts on a value that isn't open.
remove_speaker :: (manager: Speaker_Manager, name: string) -> ok: bool {
    if !is_open(manager.handle, "remove_speaker") return false;
    return C.SpeakerEmbeddingManagerRemove(manager.handle, temp_c_string(name)) != 0;
}

// True if a voice has that name. Asserts on a value that isn't open.
has_speaker :: (manager: Speaker_Manager, name: string) -> bool {
    if !is_open(manager.handle, "has_speaker") return false;
    return C.SpeakerEmbeddingManagerContains(manager.handle, temp_c_string(name)) != 0;
} @UseResult

// How many voices are enrolled. Asserts on a value that isn't open.
num_speakers :: (manager: Speaker_Manager) -> int {
    if !is_open(manager.handle, "num_speakers") return 0;
    return C.SpeakerEmbeddingManagerNumSpeakers(manager.handle);
} @UseResult

// The names enrolled, from `context.allocator`. The text shares the array's allocation, so `array_free` releases it all.
// Asserts on a value that isn't open.
all_speakers :: (manager: Speaker_Manager) -> [] string {
    empty: [] string;
    if !is_open(manager.handle, "all_speakers") return empty;
    p := C.SpeakerEmbeddingManagerGetAllSpeakers(manager.handle);
    if !p return empty;
    defer C.SpeakerEmbeddingManagerFreeAllSpeakers(p);
    count, text_bytes := 0, 0;
    while p[count] {
        text_bytes += c_style_strlen(p[count]);
        count += 1;
    }
    if !count return empty;
    names: [] string;
    names.count = count;
    names.data = alloc(count * size_of(string) + text_bytes);
    text := cast(*u8) (names.data + count);
    for *names {
        it.count = c_style_strlen(p[it_index]);
        it.data = text;
        memcpy(text, p[it_index], it.count);
        text += it.count;
    }
    return names;
} @UseResult

// The enrolled voice closest to `embedding`, or "" if none has at least `threshold` (0 to 1) cosine similarity. The name
// comes from `context.allocator`; release it with `free`. Fails if the embedding has the wrong length.
search_speaker :: (manager: Speaker_Manager, embedding: [] float32, threshold: float32 = 0.5) -> name: string, error: string {
    problem := embedding_problem("search_speaker", manager, embedding);
    if problem return "", problem;
    p := C.SpeakerEmbeddingManagerSearch(manager.handle, embedding.data, threshold);
    if !p return "", "";
    defer C.SpeakerEmbeddingManagerFreeSearch(p);
    return copy_text(p), "";
} @UseResult

// One voice from [best_speakers].
Speaker_Match :: struct {
    score: float32;
    name: string;
}

// Up to `count` enrolled voices with at least `threshold` similarity, best first, from `context.allocator`. The names
// share the array's allocation, so `array_free` releases it all. Fails if the embedding has the wrong length.
best_speakers :: (manager: Speaker_Manager, embedding: [] float32, threshold: float32 = 0.5, count := 3) -> [] Speaker_Match, error: string {
    empty: [] Speaker_Match;
    problem := embedding_problem("best_speakers", manager, embedding);
    if problem return empty, problem;
    if count < 0 || count > S32_MAX return empty, tprint("sherpa-onnx.best_speakers: count must not be negative, not %", count);
    if !count return empty, "";
    r := C.SpeakerEmbeddingManagerGetBestMatches(manager.handle, embedding.data, threshold, cast(s32) count);
    if !r return empty, "";
    defer C.SpeakerEmbeddingManagerFreeBestMatches(r);
    if r.count <= 0 return empty, "";
    text_bytes := 0;
    for 0..r.count - 1 text_bytes += c_style_strlen(r.matches[it].name);
    matches: [] Speaker_Match;
    matches.count = r.count;
    matches.data = alloc(r.count * size_of(Speaker_Match) + text_bytes);
    text := cast(*u8) (matches.data + matches.count);
    for *matches {
        from := *r.matches[it_index];
        it.score = from.score;
        it.name.count = c_style_strlen(from.name);
        it.name.data = text;
        memcpy(text, from.name, it.name.count);
        text += it.name.count;
    }
    return matches, "";
} @UseResult

// True if `embedding` matches the voice enrolled as `name` with at least `threshold` similarity. Fails if there's no voice
// of that name, or the embedding has the wrong length.
verify_speaker :: (manager: Speaker_Manager, name: string, embedding: [] float32, threshold: float32 = 0.5) -> matches: bool, error: string {
    problem := embedding_problem("verify_speaker", manager, embedding);
    if problem return false, problem;
    if !C.SpeakerEmbeddingManagerContains(manager.handle, temp_c_string(name)) {
        return false, tprint("sherpa-onnx.verify_speaker: no voice is enrolled as \"%\"", name);
    }
    return C.SpeakerEmbeddingManagerVerify(manager.handle, temp_c_string(name), embedding.data, threshold) != 0, "";
} @UseResult

// ---- Resampling -------------------------------------------------------------------------------------------------

// Changes the sample rate of a stream of audio. Recognizers resample for you; this is for your own use of audio, such as
// feeding a VAD.
//
// ```jai
// resampler, error := open_resampler(16000, 8000);
// defer close(*resampler);
// assert(error == "");
//
// second: [16000] float32;
// out:, error = resample(resampler, second, flush = true);
// defer array_free(out);
// assert(error == "" && out.count >= 7998 && out.count <= 8002);
// ```
Sherpa_Resampler :: struct {
    handle: *C.LinearResampler;
}

// Makes a resampler between two rates. Pair it with [close], which is safe even when this fails.
open_resampler :: (input_rate: int, output_rate: int) -> Sherpa_Resampler, error: string {
    problem := rate_problem("open_resampler", input_rate);
    if !problem problem = rate_problem("open_resampler", output_rate);
    if problem return .{}, problem;
    // Upstream's own choice in its resampling code: just below the lower Nyquist frequency, with a width of 6.
    cutoff := 0.99 * 0.5 * cast(float32) min(input_rate, output_rate);
    handle := C.CreateLinearResampler(cast(s32) input_rate, cast(s32) output_rate, cutoff, 6);
    if !handle return .{}, "sherpa-onnx.open_resampler: sherpa-onnx couldn't make a resampler";
    return .{ handle }, "";
} @Opens

// Frees the resampler, and zeroes it. Safe twice, and on a zero or failed value.
close :: (resampler: *Sherpa_Resampler) {
    if resampler.handle C.DestroyLinearResampler(resampler.handle);
    resampler.* = .{};
}

// Converts the next piece of a stream, from `context.allocator`; release it with `array_free`. Set `flush` on the last piece.
resample :: (resampler: Sherpa_Resampler, samples: [] float32, flush := false) -> [] float32, error: string {
    empty: [] float32;
    if !resampler.handle return empty, not_open("resample", "Sherpa_Resampler");
    if samples.count > S32_MAX return empty, tprint("sherpa-onnx.resample: % samples is too many at once", samples.count);
    p := C.LinearResamplerResample(resampler.handle, samples.data, cast(s32) samples.count, ifx flush then cast(s32) 1 else 0);
    if !p return empty, "";
    defer C.LinearResamplerResampleFree(p);
    return copy_floats(p.samples, p.n), "";
} @UseResult

// Forgets the audio so far, for an unrelated stream. Asserts on a value that isn't open.
reset :: (resampler: Sherpa_Resampler) {
    if !is_open(resampler.handle, "reset") return;
    C.LinearResamplerReset(resampler.handle);
}

#scope_file

#import "Basic";
#import "String";
#import "File_Utilities";
#import "Math";

// Rates outside this make sherpa-onnx's resampler throw an exception it doesn't catch (zero and below), or run for
// minutes on a second of audio (single digits).
MIN_SAMPLE_RATE :: 1000;
MAX_SAMPLE_RATE :: 1_000_000;

rate_problem :: (procedure: string, sample_rate: int) -> string {
    if sample_rate < MIN_SAMPLE_RATE || sample_rate > MAX_SAMPLE_RATE {
        return tprint("sherpa-onnx.%: sample rate must be from % to %, not %", procedure, MIN_SAMPLE_RATE, MAX_SAMPLE_RATE, sample_rate);
    }
    return "";
}

audio_problem :: (procedure: string, samples: [] float32, sample_rate: int) -> string {
    problem := rate_problem(procedure, sample_rate);
    if problem return problem;
    if samples.count > S32_MAX return tprint("sherpa-onnx.%: % samples is too many at once; the limit is %", procedure, samples.count, S32_MAX);
    return "";
}

embedding_problem :: (procedure: string, manager: Speaker_Manager, embedding: [] float32) -> string {
    if !manager.handle return not_open(procedure, "Speaker_Manager");
    if embedding.count != manager.dimension {
        return tprint("sherpa-onnx.%: the embedding has % values, and this manager's have %", procedure, embedding.count, manager.dimension);
    }
    return "";
}

not_open :: (procedure: string, type: string) -> string {
    return tprint("sherpa-onnx.%: this % isn't open", procedure, type);
}

// For procedures with no way to return an error. When assertions are compiled out, or a handler returns, the caller
// still doesn't pass null to C.
is_open :: (handle: *void, procedure: string, loc := #caller_location) -> bool {
    if handle return true;
    assert(false, "sherpa-onnx.%: this value isn't open", procedure, loc = loc);
    return false;
}

both_open :: (first: *void, second: *void, procedure: string, loc := #caller_location) -> bool {
    return is_open(first, procedure, loc) && is_open(second, procedure, loc);
}

// sherpa-onnx ends the program on a decoding method it doesn't know, and refuses hotwords without beam search.
decoding_problem :: (procedure: string, config: $T) -> string {
    method := config.decoding_method;
    if method != "greedy_search" && method != "modified_beam_search" {
        return tprint("sherpa-onnx.%: decoding_method must be greedy_search or modified_beam_search, not \"%\"", procedure, method);
    }
    if config.hotwords_file && method != "modified_beam_search" {
        return tprint("sherpa-onnx.%: hotwords_file needs decoding_method = \"modified_beam_search\"", procedure);
    }
    return "";
}

// The files exist, so what's left is what's in them. sherpa-onnx's reason goes only to its own log.
refused :: (procedure: string) -> string {
    return tprint("sherpa-onnx.%: sherpa-onnx refused this config. Every file it names exists, so one may be corrupt, or not the kind of file its member expects", procedure);
}

wave_read_problem :: (procedure: string, path: string) -> string {
    if !file_exists(path) return tprint("sherpa-onnx.%: no such file: %", procedure, path);
    return tprint("sherpa-onnx.%: % isn't a WAV file this can read", procedure, path);
}

wave_from :: (p: *C.Wave) -> Sherpa_Wave {
    wave: Sherpa_Wave;
    wave.handle = p;
    wave.sample_rate = p.sample_rate;
    wave.samples.data = p.samples;
    wave.samples.count = p.num_samples;
    return wave;
}

audio_from :: (p: *C.GeneratedAudio) -> Sherpa_Audio, error: string {
    if !p return .{}, "sherpa-onnx.generate: nothing could be made of this text; it may be empty, or have nothing the voice's lexicon knows";
    audio: Sherpa_Audio;
    audio.handle = p;
    audio.sample_rate = p.sample_rate;
    audio.samples.data = p.samples;
    audio.samples.count = p.n;
    if p.n <= 0 return audio, "sherpa-onnx.generate: this text gave no audio";
    return audio, "";
}

options_to_c :: (tts: Tts, options: Tts_Options) -> C.GenerationConfig, error: string {
    c: C.GenerationConfig;
    if !tts.handle return c, not_open("generate", "Tts");
    speakers := C.OfflineTtsNumSpeakers(tts.handle);
    if options.speaker < 0 || (speakers > 0 && options.speaker >= speakers) {
        return c, tprint("sherpa-onnx.generate: speaker % doesn't exist; this model has %", options.speaker, speakers);
    }
    if options.reference_audio.count > S32_MAX return c, tprint("sherpa-onnx.generate: % samples of reference audio is too many", options.reference_audio.count);
    if options.reference_audio.count {
        problem := rate_problem("generate", options.reference_sample_rate);
        if problem return c, problem;
    }
    c.sid = cast(s32) options.speaker;
    c.speed = options.speed;
    c.silence_scale = options.silence_scale;
    c.reference_audio = options.reference_audio.data;
    c.reference_audio_len = cast(s32) options.reference_audio.count;
    c.reference_sample_rate = cast(s32) options.reference_sample_rate;
    if options.reference_text c.reference_text = temp_c_string(options.reference_text);
    c.num_steps = cast(s32) options.num_steps;
    if options.extra c.extra = temp_c_string(options.extra);
    return c, "";
}

copy_text :: (p: *u8) -> string {
    if !p return "";
    text := to_string(p);
    if !text return "";
    return copy_string(text);
}

copy_strings :: (p: **u8, count: s32) -> [] string {
    out: [] string;
    if !p || count <= 0 return out;
    out = NewArray(count, string);
    for *out it.* = copy_text(p[it_index]);
    return out;
}

free_strings :: (strings: [] string) {
    for strings free(it);
    array_free(strings);
}

copy_floats :: (p: *float32, count: s32) -> [] float32 {
    out: [] float32;
    if !p || count <= 0 return out;
    out = NewArray(count, float32, false);
    memcpy(out.data, p, count * size_of(float32));
    return out;
}
