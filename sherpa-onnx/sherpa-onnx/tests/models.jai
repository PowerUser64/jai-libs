// Real inference against small models. Each test skips itself, saying so, if its model is not there. Get them with
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model all
// Set SHERPA_ONNX_MODELS to use a folder other than models/.
//
// Expected transcripts: test_wavs/trans.txt, which ships with the models, for the offline model. For the streaming model,
// the output of upstream's own release binary (bin/sherpa-onnx) on this clip, including its one wrong word at the end.
#import "Basic";
#import "String";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "sherpa-onnx";

ONLINE_DIR :: "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17";
OFFLINE_DIR :: "sherpa-onnx-zipformer-small-en-2023-06-26";
KWS_DIR :: "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01";
PIPER_DIR :: "vits-piper-en_US-amy-low";
SPEAKER :: "nemo_en_speakerverification_speakernet.onnx";
VAD_FILE :: "silero_vad_v5.onnx";

TRANSCRIPT_0 :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS";
STREAMING_0 :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROFFELS";

model_path :: (name: string) -> string {
    root := environment_variable("SHERPA_ONNX_MODELS");
    if !root root = tprint("%../../models", #filepath);
    return tprint("%/%", root, name);
}


offline_transcribes_exactly :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config, config_error := offline_config_from_folder(folder);
    require(config_error == "");
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    wave := read_wave(tprint("%/test_wavs/0.wav", folder));
    defer close(*wave);
    require(wave.handle != null);
    expect_equal(transcribe(recognizer, wave), TRANSCRIPT_0);

    // The long-hand route, with the details.
    stream := create_stream(recognizer);
    defer close(*stream);
    accept_waveform(stream, wave.samples, wave.sample_rate);
    decode(recognizer, stream);
    result := get_result(stream);
    expect_equal(result.text, TRANSCRIPT_0);
    expect(result.tokens.count > 10);
    expect_equal(result.timestamps.count, result.tokens.count);
    for 1..result.timestamps.count - 1 expect(result.timestamps[it] >= result.timestamps[it - 1]);
    last := result.timestamps[result.timestamps.count - 1];
    seconds := cast(float32) wave.samples.count / cast(float32) wave.sample_rate;
    expect(last > 0.5 * seconds && last <= seconds, tprint("last token at % of %", last, seconds));
    expect(contains(result.json, "\"text\""));
} @test

offline_handles_other_rates_and_batches :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config := offline_config_from_folder(folder);
    config.model_config.num_threads = 2;
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    first := read_wave(tprint("%/test_wavs/0.wav", folder));
    second := read_wave(tprint("%/test_wavs/8k.wav", folder));
    defer close(*first);
    defer close(*second);
    expect_equal(second.sample_rate, 8000);

    streams: [2] Offline_Stream;
    streams[0] = create_stream(recognizer);
    streams[1] = create_stream(recognizer);
    defer close(*streams[0]);
    defer close(*streams[1]);
    accept_waveform(streams[0], first.samples, first.sample_rate);
    accept_waveform(streams[1], second.samples, second.sample_rate);
    decode(recognizer, streams);
    expect_equal(get_result(streams[0]).text, TRANSCRIPT_0);
    expect(contains(get_result(streams[1]).text, "HESTER PRYNNE"), get_result(streams[1]).text);
} @test

streaming_matches_upstream_and_calls_back :: (t: *Test) {
    folder := model_path(ONLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config, config_error := online_config_from_folder(folder);
    require(config_error == "");
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    wave := read_wave(tprint("%/test_wavs/0.wav", folder));
    defer close(*wave);

    Seen :: struct {
        partials: int;
        finals: int;
        longest: int;
    }
    seen: Seen;
    text := transcribe_streaming(recognizer, wave.samples, wave.sample_rate, *seen, (seen: *Seen, text: string, is_final: bool) {
        if is_final seen.finals += 1;
        else seen.partials += 1;
        if text.count < seen.longest && !is_final seen.longest = -1000000; // partial results only ever grow here
        seen.longest = max(seen.longest, text.count);
    });
    expect_equal(text, STREAMING_0);
    expect(seen.partials > 3, tprint("% partial results", seen.partials));
    expect_equal(seen.finals, 1);
    expect(seen.longest == STREAMING_0.count, tprint("longest partial %", seen.longest));

    // One chunk or many, the words are the same.
    stream := create_stream(recognizer);
    defer close(*stream);
    accept_silence(stream, wave.sample_rate);
    accept_waveform(stream, wave.samples, wave.sample_rate);
    input_finished(stream, wave.sample_rate);
    decode_ready(recognizer, stream);
    expect_equal(get_result(recognizer, stream).text, STREAMING_0);
} @test

voice_activity_finds_the_speech :: (t: *Test) {
    model := model_path(VAD_FILE);
    if !file_exists(model) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", model));
    clips := model_path(ONLINE_DIR);
    if !file_exists(clips) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", clips));
    speech := read_wave(tprint("%/test_wavs/0.wav", clips));
    defer close(*speech);
    require(speech.sample_rate == 16000);

    // Two seconds of silence, the clip, two seconds of silence.
    gap := 2 * 16000;
    audio := NewArray(gap + speech.samples.count + gap, float32);
    defer array_free(audio);
    memcpy(audio.data + gap, speech.samples.data, speech.samples.count * size_of(float32));

    vad, error := open_vad(vad_config_from_file(model));
    defer close(*vad);
    require(error == "");

    segments := find_speech(vad, audio);
    require(segments.count >= 1);
    first := segments[0];
    last := segments[segments.count - 1];
    last_end := last.start + last.samples.count;
    expect(first.start >= gap - 16000 && first.start < gap + 16000, tprint("speech starts at sample %", first.start));
    expect(last_end > gap + speech.samples.count - 16000 && last_end <= audio.count, tprint("speech ends at sample %", last_end));
    for segments expect(it.samples.count > 0);

    // Silence alone has none.
    quiet := NewArray(3 * 16000, float32);
    defer array_free(quiet);
    expect_equal(find_speech(vad, quiet).count, 0);
} @test

keywords_are_spotted_in_the_right_clips :: (t: *Test) {
    folder := model_path(KWS_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    clips := model_path(ONLINE_DIR);
    if !file_exists(clips) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", clips));
    config, config_error := keyword_config_from_folder(folder);
    require(config_error == "");
    config.keywords_buf = "▁ L IGHT ▁UP @LIGHT_UP\n▁LOVE LY ▁CHI L D @LOVELY_CHILD\n";
    config.keywords_file = "";
    spotter, error := open_keyword_spotter(config);
    defer close(*spotter);
    require(error == "");

    Found :: struct {
        names: [..] string;
    }
    note :: (found: *Found, hit: Keyword_Result) {
        array_add(*found.names, copy_temporary_string(hit.keyword));
    }

    first := read_wave(tprint("%/test_wavs/0.wav", clips));
    second := read_wave(tprint("%/test_wavs/1.wav", clips));
    defer close(*first);
    defer close(*second);

    a: Found;
    a.names.allocator = temp;
    expect_equal(spot_keywords(spotter, first.samples, first.sample_rate, *a, note), 1);
    require(a.names.count == 1);
    expect_equal(a.names[0], "LIGHT_UP");

    b: Found;
    b.names.allocator = temp;
    expect_equal(spot_keywords(spotter, second.samples, second.sample_rate, *b, note), 1);
    require(b.names.count == 1);
    expect_equal(b.names[0], "LOVELY_CHILD");
} @test

speakers_are_told_apart :: (t: *Test) {
    model := model_path(SPEAKER);
    if !file_exists(model) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", model));
    clips := model_path(ONLINE_DIR);
    if !file_exists(clips) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", clips));
    extractor, error := open_speaker_embedding_extractor(.{ model = model, num_threads = 2 });
    defer close(*extractor);
    require(error == "");
    dim := dimension(extractor);
    expect(dim > 0);

    // In LibriSpeech, 0.wav is speaker 1089; 1.wav and 8k.wav are both speaker 1221.
    embed :: (extractor: Speaker_Embedding_Extractor, path: string) -> [] float32 {
        wave := read_wave(path);
        defer close(*wave);
        return compute_embedding(extractor, wave.samples, wave.sample_rate);
    }
    one := embed(extractor, tprint("%/test_wavs/0.wav", clips));
    two := embed(extractor, tprint("%/test_wavs/1.wav", clips));
    two_again := embed(extractor, tprint("%/test_wavs/8k.wav", clips));
    require(one.count == dim && two.count == dim && two_again.count == dim);

    manager := open_speaker_manager(dim);
    defer close(*manager);
    expect(add_speaker(manager, "speaker-1089", one));
    expect(add_speaker(manager, "speaker-1221", two));

    expect_equal(search_speaker(manager, two_again, 0.3), "speaker-1221");
    expect(verify_speaker(manager, "speaker-1221", two_again, 0.3));
    expect(!verify_speaker(manager, "speaker-1089", two_again, 0.3));
} @test

text_to_speech_round_trips_through_recognition :: (t: *Test) {
    voice := model_path(PIPER_DIR);
    if !file_exists(voice) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", voice));
    ears := model_path(OFFLINE_DIR);
    if !file_exists(ears) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", ears));
    config, config_error := tts_config_from_folder(voice);
    require(config_error == "");
    tts, error := open_tts(config);
    defer close(*tts);
    require(error == "");
    expect_equal(sample_rate(tts), 16000);
    expect_equal(num_speakers(tts), 1);

    SENTENCE :: "The quick brown fox jumps over the lazy dog.";

    Progress :: struct {
        calls: int;
        samples: int;
        last: float32;
    }
    progress: Progress;
    audio, generate_error := generate(tts, SENTENCE, *progress, (p: *Progress, chunk: [] float32, done: float32) -> bool {
        p.calls += 1;
        p.samples += chunk.count;
        p.last = done;
        return true;
    });
    defer close(*audio);
    require(generate_error == "");
    expect_equal(audio.sample_rate, 16000);
    seconds := cast(float32) audio.samples.count / 16000;
    expect(seconds > 1 && seconds < 6, tprint("% seconds of speech", seconds));
    expect(progress.calls >= 1);
    expect_equal(progress.samples, audio.samples.count);
    expect(abs(progress.last - 1) < 0.01, tprint("progress ended at %", progress.last));

    config_ears := offline_config_from_folder(ears);
    recognizer, recognizer_error := open_recognizer(config_ears);
    defer close(*recognizer);
    require(recognizer_error == "");
    heard := transcribe(recognizer, audio.samples, audio.sample_rate);
    for string.["QUICK", "BROWN", "FOX", "LAZY", "DOG"] expect(contains(heard, it), heard);

    // A slower voice takes longer; stopping early stops early.
    slow, slow_error := generate(tts, SENTENCE, .{ speed = 0.5 });
    defer close(*slow);
    require(slow_error == "");
    expect(slow.samples.count > audio.samples.count * 3 / 2, tprint("% against %", slow.samples.count, audio.samples.count));

    stops: Progress;
    stopped, stop_error := generate(tts, "One sentence here. Then another sentence here. And one more sentence.", *stops, (p: *Progress, chunk: [] float32, done: float32) -> bool {
        p.calls += 1;
        return false;
    });
    defer close(*stopped);
    expect_equal(stops.calls, 1);
} @test
