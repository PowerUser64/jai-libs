// sherpa-onnx: offline speech recognition, streaming recognition, text to speech, voice activity detection, keyword
// spotting and speaker identification, running on onnxruntime with no network and no system packages.
//
//     #import "sherpa-onnx";
//
//     config, error := offline_config_from_folder("models/sherpa-onnx-zipformer-small-en-2023-06-26");
//     recognizer:, error = open_recognizer(config);
//     defer close(*recognizer);
//     wave := read_wave("speech.wav");
//     defer close(*wave);
//     print("%\n", transcribe(recognizer, wave));
//
// Conventions used throughout:
// - Everything that holds a C resource has `close(*x)`. It is safe to call on something that failed to open, and twice.
// - `open_*` procedures return the object and an `error` string, empty on success. Upstream prints its detailed reason
//   on stderr. Missing and corrupt model files are errors, not crashes.
// - Text and arrays returned by value (results, embeddings, resampled audio) use temporary storage. Copy what you keep,
//   and call `reset_temporary_storage` now and then in long-running loops.
// - Audio is mono `float32` in the range -1 to 1, at any sample rate.
//
// The C API stays available as `C`, for example `C.CreateOfflineRecognizer`. Punctuation, audio tagging, diarization,
// denoising, source separation, language identification, forced alignment and diacritization are reachable there.

C :: #import,file "c.jai";

#load "config.jai";

// The version of sherpa-onnx in the archive, such as "2.0.3".
sherpa_version :: () -> string {
    return to_string(C.GetVersionStr());
}

sherpa_git_sha1 :: () -> string {
    return to_string(C.GetGitSha1());
}

onnxruntime_version :: () -> string {
    return to_string(C.GetOnnxruntimeVersionStr());
}

// ---- WAV files --------------------------------------------------------------------------------------------------

// Mono audio read from a WAV file. `samples` belongs to the wave until [close].
Wave :: struct {
    samples: [] float32;
    sample_rate: s32;
    handle: *C.Wave;
}

// Reads a mono WAV file (PCM or float), giving samples in the range -1 to 1.
read_wave :: (path: string) -> Wave, error: string {
    return wave_from(C.ReadWave(temp_c_string(path)), path);
}

// Parses a whole WAV file that is already in memory.
read_wave_from_memory :: (data: [] u8) -> Wave, error: string {
    return wave_from(C.ReadWaveFromBinaryData(data.data, cast(s32) data.count), "memory");
}

close :: (wave: *Wave) {
    if wave.handle C.FreeWave(wave.handle);
    wave.* = .{};
}

// Writes mono 16-bit PCM. Returns false if the file could not be written.
write_wave :: (path: string, samples: [] float32, sample_rate: s32) -> ok: bool {
    return C.WriteWave(samples.data, cast(s32) samples.count, sample_rate, temp_c_string(path)) != 0;
}

// The bytes of a mono 16-bit PCM WAV file, in temporary storage.
write_wave_to_memory :: (samples: [] float32, sample_rate: s32) -> [] u8 {
    out: [] u8;
    out.count = C.WaveFileSize(cast(s32) samples.count);
    out.data = talloc(out.count);
    C.WriteWaveToBuffer(samples.data, cast(s32) samples.count, sample_rate, out.data);
    return out;
}

// Audio with several channels, read from a WAV file. `channels[i]` belongs to the wave until [close].
Multi_Channel_Wave :: struct {
    channels: [][] float32;
    sample_rate: s32;
    handle: *C.MultiChannelWave;
}

read_wave_channels :: (path: string) -> Multi_Channel_Wave, error: string {
    wave: Multi_Channel_Wave;
    p := C.ReadWaveMultiChannel(temp_c_string(path));
    if !p return wave, tprint("cannot read the WAV file %", path);
    wave.handle = p;
    wave.sample_rate = p.sample_rate;
    wave.channels = NewArray(p.num_channels, [] float32);
    for *wave.channels {
        it.data = p.samples[it_index];
        it.count = p.num_samples;
    }
    return wave, "";
}

close :: (wave: *Multi_Channel_Wave) {
    if wave.handle {
        C.FreeMultiChannelWave(wave.handle);
        array_free(wave.channels);
    }
    wave.* = .{};
}

// Writes 16-bit PCM with one entry of `channels` per channel. All must be the same length.
write_wave_channels :: (path: string, channels: [][] float32, sample_rate: s32) -> ok: bool {
    if !channels.count return false;
    pointers := temp_array(channels.count, *float32);
    for channels {
        if it.count != channels[0].count return false;
        pointers[it_index] = it.data;
    }
    return C.WriteWaveMultiChannel(pointers.data, cast(s32) channels[0].count, sample_rate, cast(s32) channels.count, temp_c_string(path)) != 0;
}

// ---- Non-streaming recognition ----------------------------------------------------------------------------------

Offline_Recognizer :: struct {
    handle: *C.OfflineRecognizer;
}

Offline_Stream :: struct {
    handle: *C.OfflineStream;
}

// What was recognized in one stream, in temporary storage. Members a model does not produce are empty.
Offline_Result :: struct {
    text: string;
    tokens: [] string;
    timestamps: [] float32; // seconds; one per token
    durations: [] float32; // seconds; one per token, on models that give them
    lang, emotion, event: string; // from SenseVoice
    json: string; // all of the above, as upstream writes it
}

open_recognizer :: (config: Offline_Recognizer_Config) -> Offline_Recognizer, error: string {
    result: Offline_Recognizer;
    c := to_c(config);
    result.handle = C.CreateOfflineRecognizer(*c);
    if !result.handle return result, "sherpa-onnx rejected the offline recognizer's config; see stderr for why";
    return result, "";
}

// The C form of a config, in temporary storage, for use with `C` procedures.
to_c :: (config: Offline_Recognizer_Config) -> C.OfflineRecognizerConfig {
    c: C.OfflineRecognizerConfig;
    fill(*c, config);
    return c;
}

close :: (recognizer: *Offline_Recognizer) {
    if recognizer.handle C.DestroyOfflineRecognizer(recognizer.handle);
    recognizer.handle = null;
}

create_stream :: (recognizer: Offline_Recognizer) -> Offline_Stream {
    return .{ C.CreateOfflineStream(recognizer.handle) };
}

// A stream with extra hotwords, for models and decoding methods that support them.
create_stream :: (recognizer: Offline_Recognizer, hotwords: string) -> Offline_Stream {
    return .{ C.CreateOfflineStreamWithHotwords(recognizer.handle, temp_c_string(hotwords)) };
}

close :: (stream: *Offline_Stream) {
    if stream.handle C.DestroyOfflineStream(stream.handle);
    stream.handle = null;
}

accept_waveform :: (stream: Offline_Stream, samples: [] float32, sample_rate: s32) {
    C.AcceptWaveformOffline(stream.handle, sample_rate, samples.data, cast(s32) samples.count);
}

decode :: (recognizer: Offline_Recognizer, stream: Offline_Stream) {
    C.DecodeOfflineStream(recognizer.handle, stream.handle);
}

// Decodes several streams at once, in the recognizer's threads.
decode :: (recognizer: Offline_Recognizer, streams: [] Offline_Stream) {
    pointers := temp_array(streams.count, *C.OfflineStream);
    for streams pointers[it_index] = it.handle;
    C.DecodeMultipleOfflineStreams(recognizer.handle, pointers.data, cast(s32) streams.count);
}

get_result :: (stream: Offline_Stream) -> Offline_Result {
    out: Offline_Result;
    r := C.GetOfflineStreamResult(stream.handle);
    if !r return out;
    defer C.DestroyOfflineRecognizerResult(r);
    out.text = temp_text(r.text);
    out.tokens = temp_strings(r.tokens_arr, r.count);
    out.timestamps = temp_floats(r.timestamps, r.count);
    out.durations = temp_floats(r.durations, r.count);
    out.lang = temp_text(r.lang);
    out.emotion = temp_text(r.emotion);
    out.event = temp_text(r.event);
    out.json = temp_text(r.json);
    return out;
}

// The whole job in one call: returns the text of `samples`, in temporary storage.
transcribe :: (recognizer: Offline_Recognizer, samples: [] float32, sample_rate: s32) -> string {
    stream := create_stream(recognizer);
    defer close(*stream);
    accept_waveform(stream, samples, sample_rate);
    decode(recognizer, stream);
    return get_result(stream).text;
}

transcribe :: (recognizer: Offline_Recognizer, wave: Wave) -> string {
    return transcribe(recognizer, wave.samples, wave.sample_rate);
}

// ---- Streaming recognition --------------------------------------------------------------------------------------

Online_Recognizer :: struct {
    handle: *C.OnlineRecognizer;
}

// A stream of audio being fed to a recognizer, keyword spotter or speaker embedding extractor.
Online_Stream :: struct {
    handle: *C.OnlineStream;
}

// The text so far, in temporary storage.
Online_Result :: struct {
    text: string;
    tokens: [] string;
    timestamps: [] float32;
    json: string;
}

open_recognizer :: (config: Online_Recognizer_Config) -> Online_Recognizer, error: string {
    result: Online_Recognizer;
    c := to_c(config);
    result.handle = C.CreateOnlineRecognizer(*c);
    if !result.handle return result, "sherpa-onnx rejected the online recognizer's config; see stderr for why";
    return result, "";
}

to_c :: (config: Online_Recognizer_Config) -> C.OnlineRecognizerConfig {
    c: C.OnlineRecognizerConfig;
    fill(*c, config);
    c.hotwords_buf_size = cast(s32) config.hotwords_buf.count;
    c.model_config.tokens_buf_size = cast(s32) config.model_config.tokens_buf.count;
    return c;
}

close :: (recognizer: *Online_Recognizer) {
    if recognizer.handle C.DestroyOnlineRecognizer(recognizer.handle);
    recognizer.handle = null;
}

create_stream :: (recognizer: Online_Recognizer) -> Online_Stream {
    return .{ C.CreateOnlineStream(recognizer.handle) };
}

create_stream :: (recognizer: Online_Recognizer, hotwords: string) -> Online_Stream {
    return .{ C.CreateOnlineStreamWithHotwords(recognizer.handle, temp_c_string(hotwords)) };
}

close :: (stream: *Online_Stream) {
    if stream.handle C.DestroyOnlineStream(stream.handle);
    stream.handle = null;
}

accept_waveform :: (stream: Online_Stream, samples: [] float32, sample_rate: s32) {
    C.OnlineStreamAcceptWaveform(stream.handle, sample_rate, samples.data, cast(s32) samples.count);
}

// Feeds in silence. Streaming models need a little before speech that starts right away, or its first words can be lost:
// upstream's own programs lead with 0.5 seconds. Timestamps then count from the start of the silence.
accept_silence :: (stream: Online_Stream, sample_rate: s32, seconds: float32 = 0.5) {
    count := cast(int) (cast(float32) sample_rate * seconds);
    if count > 0 accept_waveform(stream, temp_array(count, float32), sample_rate);
}

// Tells the stream no more audio is coming, so that the tail of it gets decoded. Models look ahead, so without some
// silence after it the last word can come out cut short: this feeds in `tail_seconds` of it first, as upstream's own
// programs do. Pass 0 if your audio already ends in silence.
input_finished :: (stream: Online_Stream, sample_rate: s32, tail_seconds: float32 = 0.8) {
    accept_silence(stream, sample_rate, tail_seconds);
    C.OnlineStreamInputFinished(stream.handle);
}

is_ready :: (recognizer: Online_Recognizer, stream: Online_Stream) -> bool {
    return C.IsOnlineStreamReady(recognizer.handle, stream.handle) != 0;
}

decode :: (recognizer: Online_Recognizer, stream: Online_Stream) {
    C.DecodeOnlineStream(recognizer.handle, stream.handle);
}

decode :: (recognizer: Online_Recognizer, streams: [] Online_Stream) {
    pointers := temp_array(streams.count, *C.OnlineStream);
    for streams pointers[it_index] = it.handle;
    C.DecodeMultipleOnlineStreams(recognizer.handle, pointers.data, cast(s32) streams.count);
}

// Decodes everything the stream has buffered.
decode_ready :: (recognizer: Online_Recognizer, stream: Online_Stream) {
    while is_ready(recognizer, stream) decode(recognizer, stream);
}

get_result :: (recognizer: Online_Recognizer, stream: Online_Stream) -> Online_Result {
    out: Online_Result;
    r := C.GetOnlineStreamResult(recognizer.handle, stream.handle);
    if !r return out;
    defer C.DestroyOnlineRecognizerResult(r);
    out.text = temp_text(r.text);
    out.tokens = temp_strings(r.tokens_arr, r.count);
    out.timestamps = temp_floats(r.timestamps, r.count);
    out.json = temp_text(r.json);
    return out;
}

// True when an utterance has ended, by the endpoint rules in the config. [reset] the stream to begin the next.
is_endpoint :: (recognizer: Online_Recognizer, stream: Online_Stream) -> bool {
    return C.OnlineStreamIsEndpoint(recognizer.handle, stream.handle) != 0;
}

reset :: (recognizer: Online_Recognizer, stream: Online_Stream) {
    C.OnlineStreamReset(recognizer.handle, stream.handle);
}

// Feeds `samples` through a new stream in chunks, as live audio would arrive, and calls `on_text` whenever the text
// changes. `is_final` is true for the last call of each utterance, after which the text starts afresh. `text` lasts until
// the call returns. Returns the whole text, in temporary storage.
transcribe_streaming :: (recognizer: Online_Recognizer, samples: [] float32, sample_rate: s32, user: *$T, on_text: (user: *T, text: string, is_final: bool), chunk_seconds: float32 = 0.1) -> string {
    stream := create_stream(recognizer);
    defer close(*stream);

    finished: String_Builder;
    finished.allocator = temp;
    current := "";
    accept_silence(stream, sample_rate);

    utterance_done :: (text: string) #expand {
        on_text(user, text, true);
        if text {
            if builder_string_length(*finished) append(*finished, " ");
            append(*finished, text);
        }
    }

    chunk := cast(int) (cast(float32) sample_rate * chunk_seconds);
    if chunk < 1 chunk = 1;
    at := 0;
    while at < samples.count {
        n := min(chunk, samples.count - at);
        view: [] float32;
        view.data = samples.data + at;
        view.count = n;
        accept_waveform(stream, view, sample_rate);
        at += n;
        decode_ready(recognizer, stream);
        text := get_result(recognizer, stream).text;
        if is_endpoint(recognizer, stream) {
            utterance_done(text);
            current = "";
            reset(recognizer, stream);
        } else if text != current {
            on_text(user, text, false);
            current = text;
        }
    }
    input_finished(stream, sample_rate);
    decode_ready(recognizer, stream);
    utterance_done(get_result(recognizer, stream).text);
    push_allocator(temp);
    return builder_to_string(*finished);
}

// ---- Keyword spotting -------------------------------------------------------------------------------------------

Keyword_Spotter :: struct {
    handle: *C.KeywordSpotter;
}

// A detected keyword, in temporary storage. `keyword` is empty when none has been detected.
Keyword_Result :: struct {
    keyword: string;
    tokens: [] string;
    timestamps: [] float32;
    start_time: float32;
    json: string;
}

open_keyword_spotter :: (config: Keyword_Spotter_Config) -> Keyword_Spotter, error: string {
    result: Keyword_Spotter;
    c := to_c(config);
    result.handle = C.CreateKeywordSpotter(*c);
    if !result.handle return result, "sherpa-onnx rejected the keyword spotter's config; see stderr for why";
    return result, "";
}

to_c :: (config: Keyword_Spotter_Config) -> C.KeywordSpotterConfig {
    c: C.KeywordSpotterConfig;
    fill(*c, config);
    c.keywords_buf_size = cast(s32) config.keywords_buf.count;
    c.model_config.tokens_buf_size = cast(s32) config.model_config.tokens_buf.count;
    return c;
}

close :: (spotter: *Keyword_Spotter) {
    if spotter.handle C.DestroyKeywordSpotter(spotter.handle);
    spotter.handle = null;
}

create_stream :: (spotter: Keyword_Spotter) -> Online_Stream {
    return .{ C.CreateKeywordStream(spotter.handle) };
}

// A stream that also listens for `keywords`, given in the keywords-file format with `/` between entries. Returns a stream
// with a null handle if they cannot be parsed.
create_stream :: (spotter: Keyword_Spotter, keywords: string) -> Online_Stream {
    return .{ C.CreateKeywordStreamWithKeywords(spotter.handle, temp_c_string(keywords)) };
}

is_ready :: (spotter: Keyword_Spotter, stream: Online_Stream) -> bool {
    return C.IsKeywordStreamReady(spotter.handle, stream.handle) != 0;
}

decode :: (spotter: Keyword_Spotter, stream: Online_Stream) {
    C.DecodeKeywordStream(spotter.handle, stream.handle);
}

get_result :: (spotter: Keyword_Spotter, stream: Online_Stream) -> Keyword_Result {
    out: Keyword_Result;
    r := C.GetKeywordResult(spotter.handle, stream.handle);
    if !r return out;
    defer C.DestroyKeywordResult(r);
    out.keyword = temp_text(r.keyword);
    out.tokens = temp_strings(r.tokens_arr, r.count);
    out.timestamps = temp_floats(r.timestamps, r.count);
    out.start_time = r.start_time;
    out.json = temp_text(r.json);
    return out;
}

// Call this after each detection: the spotter holds on to a keyword until it is reset.
reset :: (spotter: Keyword_Spotter, stream: Online_Stream) {
    C.ResetKeywordStream(spotter.handle, stream.handle);
}

// Runs `samples` through a new stream and calls `on_keyword` for each detection. Returns how many there were.
spot_keywords :: (spotter: Keyword_Spotter, samples: [] float32, sample_rate: s32, user: *$T, on_keyword: (user: *T, found: Keyword_Result), keywords := "") -> int {
    stream := ifx keywords then create_stream(spotter, keywords) else create_stream(spotter);
    if !stream.handle return 0;
    defer close(*stream);

    count := 0;
    pump :: () #expand {
        while is_ready(spotter, stream) {
            decode(spotter, stream);
            found := get_result(spotter, stream);
            if found.keyword {
                count += 1;
                on_keyword(user, found);
                reset(spotter, stream);
            }
        }
    }

    accept_silence(stream, sample_rate);
    accept_waveform(stream, samples, sample_rate);
    pump();
    input_finished(stream, sample_rate); // the silence lets a keyword at the very end finish
    pump();
    return count;
}

// ---- Voice activity detection -----------------------------------------------------------------------------------

Vad :: struct {
    handle: *C.VoiceActivityDetector;
    window_size: int;
}

// A stretch of speech. `start` is in samples from the beginning of the audio; `samples` uses temporary storage.
Speech_Segment :: struct {
    start: s64;
    samples: [] float32;
}

// `buffer_seconds` bounds how much audio may be pending. Keep it longer than `max_speech_duration`.
open_vad :: (config: Vad_Config, buffer_seconds: float32 = 60) -> Vad, error: string {
    result: Vad;
    c := to_c(config);
    result.handle = C.CreateVoiceActivityDetector(*c, buffer_seconds);
    if !result.handle return result, "sherpa-onnx rejected the voice activity detector's config; see stderr for why";
    using_ten := config.ten_vad.model.count > 0;
    result.window_size = ifx using_ten then config.ten_vad.window_size else config.silero_vad.window_size;
    if !result.window_size result.window_size = ifx using_ten then 256 else 512;
    return result, "";
}

to_c :: (config: Vad_Config) -> C.VadModelConfig {
    c: C.VadModelConfig;
    fill(*c, config);
    return c;
}

close :: (vad: *Vad) {
    if vad.handle C.DestroyVoiceActivityDetector(vad.handle);
    vad.handle = null;
}

// Audio must be at the config's sample rate, in any size of chunk. (The C function asks for one window at a time, since
// it only reports one decision per call. This takes care of that.)
accept_waveform :: (vad: Vad, samples: [] float32) {
    at := 0;
    while at < samples.count {
        n := min(vad.window_size, samples.count - at);
        C.VoiceActivityDetectorAcceptWaveform(vad.handle, samples.data + at, cast(s32) n);
        at += n;
    }
}

// True while speech is going on at the point the audio has reached.
is_speech :: (vad: Vad) -> bool {
    return C.VoiceActivityDetectorDetected(vad.handle) != 0;
}

// Treats the end of the audio so far as the end of any speech in progress.
flush :: (vad: Vad) {
    C.VoiceActivityDetectorFlush(vad.handle);
}

// Clears all state, for unrelated audio.
reset :: (vad: Vad) {
    C.VoiceActivityDetectorReset(vad.handle);
}

// Takes the oldest finished segment, if there is one.
next_segment :: (vad: Vad) -> Speech_Segment, found: bool {
    out: Speech_Segment;
    if C.VoiceActivityDetectorEmpty(vad.handle) != 0 return out, false;
    p := C.VoiceActivityDetectorFront(vad.handle);
    defer C.VoiceActivityDetectorPop(vad.handle);
    if !p return out, false;
    defer C.DestroySpeechSegment(p);
    out.start = p.start;
    out.samples = temp_floats(p.samples, p.n);
    return out, true;
}

// The whole job in one call: all the speech in `samples`, in temporary storage. Leaves the detector reset.
find_speech :: (vad: Vad, samples: [] float32) -> [] Speech_Segment {
    found: [..] Speech_Segment;
    found.allocator = temp;
    accept_waveform(vad, samples);
    flush(vad);
    while true {
        segment, ok := next_segment(vad);
        if !ok break;
        array_add(*found, segment);
    }
    reset(vad);
    return found;
}

// ---- Text to speech ---------------------------------------------------------------------------------------------

Tts :: struct {
    handle: *C.OfflineTts;
}

// Generated speech. `samples` belongs to the audio until [close].
Audio :: struct {
    samples: [] float32;
    sample_rate: s32;
    handle: *C.GeneratedAudio;
}

Generation_Options :: struct {
    speaker: s32; // for models with several voices; see [num_speakers]
    speed: float32 = 1;
    silence_scale: float32 = 0.2;
    reference_audio: [] float32; // for zero-shot models such as ZipVoice and Pocket
    reference_sample_rate: s32;
    reference_text: string;
    num_steps: s32; // diffusion steps, on models that use them; 0 means the model's default
    extra: string; // a JSON object of model-specific options
}

open_tts :: (config: Tts_Config) -> Tts, error: string {
    result: Tts;
    c := to_c(config);
    result.handle = C.CreateOfflineTts(*c);
    if !result.handle return result, "sherpa-onnx rejected the text-to-speech config; see stderr for why";
    return result, "";
}

to_c :: (config: Tts_Config) -> C.OfflineTtsConfig {
    c: C.OfflineTtsConfig;
    fill(*c, config);
    return c;
}

close :: (tts: *Tts) {
    if tts.handle C.DestroyOfflineTts(tts.handle);
    tts.handle = null;
}

sample_rate :: (tts: Tts) -> s32 {
    return C.OfflineTtsSampleRate(tts.handle);
}

num_speakers :: (tts: Tts) -> s32 {
    return C.OfflineTtsNumSpeakers(tts.handle);
}

// Speaks `text` and returns all of it at once. `error` is non-empty if nothing was generated.
generate :: (tts: Tts, text: string, options := Generation_Options.{}) -> Audio, error: string {
    c := options_to_c(options);
    return audio_from(C.OfflineTtsGenerateWithConfig(tts.handle, temp_c_string(text), *c, null, null));
}

// As above, also handing over audio as it is generated, for playing it while the rest is computed. `on_chunk` is called
// on this thread with each new piece and the fraction done so far; return false to stop early. `chunk` lasts until the
// call returns.
generate :: (tts: Tts, text: string, user: *$T, on_chunk: (user: *T, chunk: [] float32, progress: float32) -> keep_going : bool, options := Generation_Options.{}) -> Audio, error: string {
    Thunk :: struct {
        user: *T;
        on_chunk: type_of(on_chunk);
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
            keep_going = t.on_chunk(t.user, view, progress);
        }
        return ifx keep_going then cast(s32) 1 else 0;
    }
    c := options_to_c(options);
    return audio_from(C.OfflineTtsGenerateWithConfig(tts.handle, temp_c_string(text), *c, trampoline, *thunk));
}

close :: (audio: *Audio) {
    if audio.handle C.DestroyOfflineTtsGeneratedAudio(audio.handle);
    audio.* = .{};
}

// ---- Speaker identification -------------------------------------------------------------------------------------

Speaker_Embedding_Extractor :: struct {
    handle: *C.SpeakerEmbeddingExtractor;
}

open_speaker_embedding_extractor :: (config: Speaker_Embedding_Config) -> Speaker_Embedding_Extractor, error: string {
    result: Speaker_Embedding_Extractor;
    c: C.SpeakerEmbeddingExtractorConfig;
    fill(*c, config);
    result.handle = C.CreateSpeakerEmbeddingExtractor(*c);
    if !result.handle return result, "sherpa-onnx rejected the speaker embedding extractor's config; see stderr for why";
    return result, "";
}

close :: (extractor: *Speaker_Embedding_Extractor) {
    if extractor.handle C.DestroySpeakerEmbeddingExtractor(extractor.handle);
    extractor.handle = null;
}

// The length of the embeddings this model produces.
dimension :: (extractor: Speaker_Embedding_Extractor) -> s32 {
    return C.SpeakerEmbeddingExtractorDim(extractor.handle);
}

// A vector describing the voice in `samples`, in temporary storage. Empty if there was too little audio.
compute_embedding :: (extractor: Speaker_Embedding_Extractor, samples: [] float32, sample_rate: s32) -> [] float32 {
    empty: [] float32;
    stream := Online_Stream.{ C.SpeakerEmbeddingExtractorCreateStream(extractor.handle) };
    defer close(*stream);
    accept_waveform(stream, samples, sample_rate);
    input_finished(stream, sample_rate, tail_seconds = 0);
    if C.SpeakerEmbeddingExtractorIsReady(extractor.handle, stream.handle) == 0 return empty;
    v := C.SpeakerEmbeddingExtractorComputeEmbedding(extractor.handle, stream.handle);
    if !v return empty;
    defer C.SpeakerEmbeddingExtractorDestroyEmbedding(v);
    return temp_floats(v, dimension(extractor));
}

// A set of enrolled voices to search and verify against.
Speaker_Manager :: struct {
    handle: *C.SpeakerEmbeddingManager;
}

open_speaker_manager :: (dimension: s32) -> Speaker_Manager, error: string {
    result := Speaker_Manager.{ C.CreateSpeakerEmbeddingManager(dimension) };
    if !result.handle return result, tprint("cannot create a speaker manager of dimension %", dimension);
    return result, "";
}

close :: (manager: *Speaker_Manager) {
    if manager.handle C.DestroySpeakerEmbeddingManager(manager.handle);
    manager.handle = null;
}

// Enrolls a voice. Returns false if the name is already taken or the embedding has the wrong length.
add_speaker :: (manager: Speaker_Manager, name: string, embedding: [] float32) -> ok: bool {
    if embedding.count != C.SpeakerEmbeddingManagerDim(manager.handle) return false;
    return C.SpeakerEmbeddingManagerAdd(manager.handle, temp_c_string(name), embedding.data) != 0;
}

// Enrolls a voice from several embeddings of it; they are averaged. Each must have the manager's length.
add_speaker :: (manager: Speaker_Manager, name: string, embeddings: [][] float32) -> ok: bool {
    dim := C.SpeakerEmbeddingManagerDim(manager.handle);
    if !embeddings.count return false;
    flat := temp_array(embeddings.count * dim, float32);
    for embeddings {
        if it.count != dim return false;
        memcpy(flat.data + it_index * dim, it.data, dim * size_of(float32));
    }
    return C.SpeakerEmbeddingManagerAddListFlattened(manager.handle, temp_c_string(name), flat.data, cast(s32) embeddings.count) != 0;
}

remove_speaker :: (manager: Speaker_Manager, name: string) -> ok: bool {
    return C.SpeakerEmbeddingManagerRemove(manager.handle, temp_c_string(name)) != 0;
}

has_speaker :: (manager: Speaker_Manager, name: string) -> bool {
    return C.SpeakerEmbeddingManagerContains(manager.handle, temp_c_string(name)) != 0;
}

num_speakers :: (manager: Speaker_Manager) -> s32 {
    return C.SpeakerEmbeddingManagerNumSpeakers(manager.handle);
}

// The names enrolled, in temporary storage.
all_speakers :: (manager: Speaker_Manager) -> [] string {
    names: [..] string;
    names.allocator = temp;
    p := C.SpeakerEmbeddingManagerGetAllSpeakers(manager.handle);
    if !p return names;
    defer C.SpeakerEmbeddingManagerFreeAllSpeakers(p);
    i := 0;
    while p[i] {
        array_add(*names, temp_text(p[i]));
        i += 1;
    }
    return names;
}

// The enrolled voice closest to `embedding`, in temporary storage, or "" if none has at least `threshold` (0 to 1) cosine
// similarity.
search_speaker :: (manager: Speaker_Manager, embedding: [] float32, threshold: float32 = 0.5) -> string {
    if embedding.count != C.SpeakerEmbeddingManagerDim(manager.handle) return "";
    p := C.SpeakerEmbeddingManagerSearch(manager.handle, embedding.data, threshold);
    if !p return "";
    defer C.SpeakerEmbeddingManagerFreeSearch(p);
    return temp_text(p);
}

Speaker_Match :: struct {
    score: float32;
    name: string;
}

// Up to `count` enrolled voices with at least `threshold` similarity, best first, in temporary storage.
best_speakers :: (manager: Speaker_Manager, embedding: [] float32, threshold: float32 = 0.5, count: s32 = 3) -> [] Speaker_Match {
    out: [..] Speaker_Match;
    out.allocator = temp;
    if embedding.count != C.SpeakerEmbeddingManagerDim(manager.handle) return out;
    r := C.SpeakerEmbeddingManagerGetBestMatches(manager.handle, embedding.data, threshold, count);
    if !r return out;
    defer C.SpeakerEmbeddingManagerFreeBestMatches(r);
    for 0..r.count - 1 array_add(*out, .{ r.matches[it].score, temp_text(r.matches[it].name) });
    return out;
}

// True if `embedding` matches the voice enrolled as `name` with at least `threshold` similarity.
verify_speaker :: (manager: Speaker_Manager, name: string, embedding: [] float32, threshold: float32 = 0.5) -> bool {
    if embedding.count != C.SpeakerEmbeddingManagerDim(manager.handle) return false;
    return C.SpeakerEmbeddingManagerVerify(manager.handle, temp_c_string(name), embedding.data, threshold) != 0;
}

// ---- Resampling -------------------------------------------------------------------------------------------------

// Recognizers resample for you; this is for your own use of audio, such as feeding a VAD.
Resampler :: struct {
    handle: *C.LinearResampler;
}

open_resampler :: (input_rate: s32, output_rate: s32) -> Resampler, error: string {
    result: Resampler;
    if input_rate <= 0 || output_rate <= 0 return result, tprint("bad sample rates: % to %", input_rate, output_rate);
    // Upstream's own choice in its resampling code: just below the lower Nyquist frequency, with a width of 6.
    cutoff := 0.99 * 0.5 * cast(float32) min(input_rate, output_rate);
    result.handle = C.CreateLinearResampler(input_rate, output_rate, cutoff, 6);
    if !result.handle return result, "cannot create the resampler";
    return result, "";
}

close :: (resampler: *Resampler) {
    if resampler.handle C.DestroyLinearResampler(resampler.handle);
    resampler.handle = null;
}

// Converts the next piece of a stream, in temporary storage. Set `flush` on the last piece.
resample :: (resampler: Resampler, samples: [] float32, flush := false) -> [] float32 {
    p := C.LinearResamplerResample(resampler.handle, samples.data, cast(s32) samples.count, ifx flush then cast(s32) 1 else 0);
    empty: [] float32;
    if !p return empty;
    defer C.LinearResamplerResampleFree(p);
    return temp_floats(p.samples, p.n);
}

reset :: (resampler: Resampler) {
    C.LinearResamplerReset(resampler.handle);
}

#scope_file

#import "Basic";
#import "String";
#import "File_Utilities";

wave_from :: (p: *C.Wave, name: string) -> Wave, error: string {
    wave: Wave;
    if !p return wave, tprint("cannot read the WAV file %", name);
    wave.handle = p;
    wave.sample_rate = p.sample_rate;
    wave.samples.data = p.samples;
    wave.samples.count = p.num_samples;
    return wave, "";
}

audio_from :: (p: *C.GeneratedAudio) -> Audio, error: string {
    audio: Audio;
    if !p return audio, "text-to-speech failed; see stderr for why";
    audio.handle = p;
    audio.sample_rate = p.sample_rate;
    audio.samples.data = p.samples;
    audio.samples.count = p.n;
    if p.n <= 0 return audio, "text-to-speech produced no audio; see stderr for why";
    return audio, "";
}

options_to_c :: (options: Generation_Options) -> C.GenerationConfig {
    c: C.GenerationConfig;
    c.sid = options.speaker;
    c.speed = options.speed;
    c.silence_scale = options.silence_scale;
    c.reference_audio = options.reference_audio.data;
    c.reference_audio_len = cast(s32) options.reference_audio.count;
    c.reference_sample_rate = options.reference_sample_rate;
    if options.reference_text c.reference_text = temp_c_string(options.reference_text);
    c.num_steps = options.num_steps;
    if options.extra c.extra = temp_c_string(options.extra);
    return c;
}

temp_array :: (count: int, $T: Type) -> [] T {
    out: [] T;
    out.count = count;
    out.data = talloc(count * size_of(T));
    memset(out.data, 0, count * size_of(T));
    return out;
}

temp_text :: (p: *u8) -> string {
    if !p return "";
    return copy_temporary_string(to_string(p));
}

temp_strings :: (p: **u8, count: s32) -> [] string {
    out: [] string;
    if !p || count <= 0 return out;
    out = temp_array(count, string);
    for *out it.* = temp_text(p[it_index]);
    return out;
}

temp_floats :: (p: *float32, count: s32) -> [] float32 {
    out: [] float32;
    if !p || count <= 0 return out;
    out = temp_array(count, float32);
    memcpy(out.data, p, count * size_of(float32));
    return out;
}
