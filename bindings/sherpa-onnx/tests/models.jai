// Real inference against small models. Each test skips itself, saying so, if its model is not there. Get them with
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model all
// Set SHERPA_ONNX_MODELS to use a folder other than models/.
//
// Expected transcripts: test_wavs/trans.txt, which ships with the models, for the offline model. For the streaming model,
// the output of upstream's own release binary (bin/sherpa-onnx) on this clip, including its one wrong word at the end.
#import "Basic";
#import "Math";
#import "String";
#import "File_Utilities";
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
    root := models_variable();
    if !root root = tprint("%../models", #filepath);
    return tprint("%/%", root, name);
}

// The folder with the recordings: the streaming model's, or the offline model's, which has the same files.
clips_path :: () -> string {
    clips := model_path(ONLINE_DIR);
    if !file_exists(clips) clips = model_path(OFFLINE_DIR);
    return clips;
}

// The value of SHERPA_ONNX_MODELS, or "" if it isn't set. In temporary storage on Windows.
#if OS == .WINDOWS {
    Windows_Utf8 :: #import "Windows_Utf8";
    kernel32 :: #system_library "kernel32";
    GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #foreign kernel32;

    models_variable :: () -> string {
        buffer: [4096] u16;
        name := Windows_Utf8.utf8_to_wide("SHERPA_ONNX_MODELS",, temp);
        count := GetEnvironmentVariableW(name, buffer.data, buffer.count);
        if count == 0 || count >= buffer.count return "";
        value := Windows_Utf8.wide_to_utf8(buffer.data, cast(s32) count,, temp);
        return value;
    }
} else {
    Posix :: #import "POSIX";

    models_variable :: () -> string {
        value := Posix.getenv("SHERPA_ONNX_MODELS");
        if !value return "";
        return to_string(value);
    }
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
    expect_equal(transcribe(recognizer, wave,, temp), TRANSCRIPT_0);

    // The long-hand route, with the details.
    stream := create_stream(recognizer);
    defer close(*stream);
    require(accept_waveform(*stream, wave.samples, wave.sample_rate) == "");
    require(decode(recognizer, stream) == "");
    result := stream_result(stream);
    defer free_result(*result);
    expect_equal(result.text, TRANSCRIPT_0);
    expect(result.tokens.count > 10);
    expect_equal(result.timestamps.count, result.tokens.count);
    for 1..result.timestamps.count - 1 assert_that(result.timestamps[it], at_least(result.timestamps[it - 1]));
    last := result.timestamps[result.timestamps.count - 1];
    seconds := cast(float32) wave.samples.count / cast(float32) wave.sample_rate;
    if !assert_that(last, greater_than(0.5 * seconds)) || !assert_that(last, at_most(seconds)) print("last token at % of %\n", last, seconds);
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
    require(accept_waveform(*streams[0], first.samples, first.sample_rate) == "");
    require(accept_waveform(*streams[1], second.samples, second.sample_rate) == "");
    require(decode(recognizer, streams) == "");
    expect_equal(stream_result(streams[0],, temp).text, TRANSCRIPT_0);
    heard_second := stream_result(streams[1],, temp).text;
    expect(contains(heard_second, "HESTER PRYNNE"), heard_second);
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
    },, temp);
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
    expect_equal(stream_result(recognizer, stream,, temp).text, STREAMING_0);
} @test

voice_activity_finds_the_speech :: (t: *Test) {
    model := model_path(VAD_FILE);
    if !file_exists(model) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", model));
    clips := clips_path();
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

    segments := find_speech(vad, audio,, temp);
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
    expect_equal(find_speech(vad, quiet,, temp).count, 0);
} @test

keywords_are_spotted_in_the_right_clips :: (t: *Test) {
    folder := model_path(KWS_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    clips := clips_path();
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
    clips := clips_path();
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
        return compute_embedding(extractor, wave.samples, wave.sample_rate,, temp);
    }
    one := embed(extractor, tprint("%/test_wavs/0.wav", clips));
    two := embed(extractor, tprint("%/test_wavs/1.wav", clips));
    two_again := embed(extractor, tprint("%/test_wavs/8k.wav", clips));
    require(one.count == dim && two.count == dim && two_again.count == dim);

    manager := open_speaker_manager(dim);
    defer close(*manager);
    expect_equal(add_speaker(manager, "speaker-1089", one), "");
    expect_equal(add_speaker(manager, "speaker-1221", two), "");

    expect_equal(search_speaker(manager, two_again, 0.3,, temp), "speaker-1221");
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
    if !assert_that(seconds, greater_than(1)) || !assert_that(seconds, less_than(6)) print("% seconds of speech\n", seconds);
    expect(progress.calls >= 1);
    expect_equal(progress.samples, audio.samples.count);
    if !assert_that(abs(progress.last - 1), less_than(0.01)) print("progress ended at %\n", progress.last);

    config_ears := offline_config_from_folder(ears);
    recognizer, recognizer_error := open_recognizer(config_ears);
    defer close(*recognizer);
    require(recognizer_error == "");
    heard := transcribe(recognizer, audio.samples, audio.sample_rate,, temp);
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

// ---- What used to end the program, or give a silently wrong answer ----

// Each of these aborted in sherpa-onnx, with an exception it doesn't catch, before the checks in accept_waveform and decode.
offline_refuses_what_upstream_aborts_on :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config := offline_config_from_folder(folder);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    empty: [] float32;
    text, too_little := transcribe(recognizer, empty, 16000,, temp);
    expect(contains(too_little, "too little"), too_little);
    expect_equal(text, "");

    tiny: [560] float32;
    _, too_little = transcribe(recognizer, tiny, 16000,, temp);
    expect(contains(too_little, "too little"), too_little);

    // Just long enough, measured against the sample rate rather than the count.
    enough: [3200] float32;
    _, too_little = transcribe(recognizer, enough, 16000,, temp);
    expect_equal(too_little, "");
    _, too_little = transcribe(recognizer, enough, 48000,, temp);
    expect(contains(too_little, "too little"), too_little);

    _, zero_rate := transcribe(recognizer, enough, 0,, temp);
    expect(contains(zero_rate, "sample rate"), zero_rate);
    _, negative_rate := transcribe(recognizer, enough, -1,, temp);
    expect(contains(negative_rate, "sample rate"), negative_rate);
    _, zero_wave := transcribe(recognizer, Sherpa_Wave.{},, temp);
    expect(contains(zero_wave, "sample rate"), zero_wave);

    // No audio yet, then audio twice.
    stream, stream_error := create_stream(recognizer);
    defer close(*stream);
    require(stream_error == "");
    no_audio := decode(recognizer, stream);
    expect(contains(no_audio, "no audio"), no_audio);
    require(accept_waveform(*stream, enough, 16000) == "");
    again := accept_waveform(*stream, enough, 16000);
    expect(contains(again, "already"), again);
    expect_equal(decode(recognizer, stream), "");

    // A batch: nothing to do, a stream with nothing in it, and one that was never opened.
    none: [] Offline_Stream;
    expect_equal(decode(recognizer, none), "");
    fresh, fresh_error := create_stream(recognizer);
    defer close(*fresh);
    require(fresh_error == "");
    batch: [2] Offline_Stream;
    batch[0] = stream;
    batch[1] = fresh;
    no_audio = decode(recognizer, batch);
    expect(contains(no_audio, "stream 1 has no audio"), no_audio);
    batch[1] = .{};
    not_opened := decode(recognizer, batch);
    expect(contains(not_opened, "stream 1 isn't open"), not_opened);
} @test

online_refuses_what_upstream_aborts_on :: (t: *Test) {
    folder := model_path(ONLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config := online_config_from_folder(folder);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    samples: [1600] float32;
    Nothing :: struct {}
    nothing: Nothing;
    _, zero_rate := transcribe_streaming(recognizer, samples, 0, *nothing, (n: *Nothing, text: string, is_final: bool) {},, temp);
    expect(contains(zero_rate, "sample rate"), zero_rate);

    stream, stream_error := create_stream(recognizer);
    defer close(*stream);
    require(stream_error == "");
    too_slow := accept_waveform(stream, samples, 1);
    expect(contains(too_slow, "sample rate"), too_slow);

    // Not ready yet: nothing has been fed. This is a no-op rather than undefined.
    expect(!is_ready(recognizer, stream));
    expect_equal(decode(recognizer, stream), "");

    streams: [1] Online_Stream;
    streams[0] = stream;
    expect_equal(decode(recognizer, streams), "");
    streams[0] = .{};
    not_opened := decode(recognizer, streams);
    expect(contains(not_opened, "stream 0 isn't open"), not_opened);
} @test

// sherpa-onnx calls exit() on all of these, or refuses them with nothing but a line on stderr.
recognizer_configs_are_checked_first :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    config := offline_config_from_folder(folder);
    config.decoding_method = "nope";
    a, bad_method := open_recognizer(config);
    defer close(*a);
    expect(contains(bad_method, "decoding_method"), bad_method);

    config.decoding_method = "greedy_search";
    config.hotwords_file = tprint("%/tokens.txt", folder);
    b, bad_hotwords := open_recognizer(config);
    defer close(*b);
    expect(contains(bad_hotwords, "modified_beam_search"), bad_hotwords);

    config.hotwords_file = "";
    config.rule_fsts = tprint("%/tokens.txt,/no/such/rule.fst", folder);
    c, bad_rule := open_recognizer(config);
    defer close(*c);
    expect(contains(bad_rule, "rule_fsts") && contains(bad_rule, "/no/such/rule.fst"), bad_rule);
} @test

online_recognizer_configs_are_checked_first :: (t: *Test) {
    folder := model_path(ONLINE_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    online := online_config_from_folder(folder);
    online.decoding_method = "nope";
    recognizer, online_bad_method := open_recognizer(online);
    defer close(*recognizer);
    expect(contains(online_bad_method, "decoding_method"), online_bad_method);
} @test

// Everything a result holds goes back to the allocator it came from, whichever is current at the free.
results_free_under_any_allocator :: (t: *Test) {
    offline_folder := model_path(OFFLINE_DIR);
    if !file_exists(offline_folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", offline_folder));
    online_folder := model_path(ONLINE_DIR);
    if !file_exists(online_folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", online_folder));
    wave := read_wave(tprint("%/test_wavs/0.wav", offline_folder));
    defer close(*wave);

    a: Counts;
    b: Counts;
    from_a := Allocator.{ counting, *a };
    from_b := Allocator.{ counting, *b };

    recognizer, error := open_recognizer(offline_config_from_folder(offline_folder));
    defer close(*recognizer);
    require(error == "");
    stream := create_stream(recognizer);
    defer close(*stream);
    require(accept_waveform(*stream, wave.samples, wave.sample_rate) == "");
    require(decode(recognizer, stream) == "");
    result := stream_result(stream,, from_a);
    expect_equal(result.text, TRANSCRIPT_0);
    expect(a.live > 0);
    free_result(*result,, from_b);
    expect_equal(a.live, 0);
    expect_equal(b.frees, 0);
    expect_equal(result.text, "");
    free_result(*result,, from_b);

    text := transcribe(recognizer, wave,, from_a);
    expect_equal(text, TRANSCRIPT_0);
    expect_equal(a.live, 1);
    free(text,, from_a);
    expect_equal(a.live, 0);

    online, online_error := open_recognizer(online_config_from_folder(online_folder));
    defer close(*online);
    require(online_error == "");
    live := create_stream(online);
    defer close(*live);
    require(accept_waveform(live, wave.samples, wave.sample_rate) == "");
    require(input_finished(live, wave.sample_rate) == "");
    require(decode_ready(online, live) == "");
    so_far := stream_result(online, live,, from_a);
    expect(so_far.tokens.count > 0);
    free_result(*so_far,, from_b);
    expect_equal(a.live, 0);
    expect_equal(b.frees, 0);

    Nothing :: struct {}
    nothing: Nothing;
    all := transcribe_streaming(online, wave.samples, wave.sample_rate, *nothing, (n: *Nothing, text: string, is_final: bool) {},, from_a);
    expect_equal(a.live, 1); // Nothing of its own working left behind.
    free(all,, from_a);
    expect_equal(a.live, 0);
} @test

segments_free_under_any_allocator :: (t: *Test) {
    model := model_path(VAD_FILE);
    if !file_exists(model) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", model));
    clips := clips_path();
    if !file_exists(clips) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", clips));
    speech := read_wave(tprint("%/test_wavs/0.wav", clips));
    defer close(*speech);
    vad, error := open_vad(vad_config_from_file(model));
    defer close(*vad);
    require(error == "");

    a: Counts;
    b: Counts;
    from_a := Allocator.{ counting, *a };
    from_b := Allocator.{ counting, *b };
    segments := find_speech(vad, speech.samples,, from_a);
    require(segments.count >= 1);
    expect(segments[0].samples.count > 0);
    free_segments(*segments,, from_b);
    expect_equal(a.live, 0);
    expect_equal(b.frees, 0);
    expect_equal(segments.count, 0);
    free_segments(*segments,, from_b);

    require(accept_waveform(vad, speech.samples) == "");
    flush(vad);
    one, found := next_segment(vad,, from_a);
    require(found);
    free_segment(*one,, from_b);
    expect_equal(a.live, 0);
    reset(vad);
} @test

keyword_results_free_under_any_allocator :: (t: *Test) {
    folder := model_path(KWS_DIR);
    if !file_exists(folder) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", folder));
    clips := clips_path();
    if !file_exists(clips) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", clips));
    config := keyword_config_from_folder(folder);
    config.keywords_buf = "▁ L IGHT ▁UP @LIGHT_UP\n";
    config.keywords_file = "";
    spotter, error := open_keyword_spotter(config);
    defer close(*spotter);
    require(error == "");
    wave := read_wave(tprint("%/test_wavs/0.wav", clips));
    defer close(*wave);

    a: Counts;
    b: Counts;
    stream := create_stream(spotter);
    defer close(*stream);
    require(accept_waveform(stream, wave.samples, wave.sample_rate) == "");
    require(input_finished(stream, wave.sample_rate) == "");
    detected := false;
    while is_ready(spotter, stream) {
        require(decode(spotter, stream) == "");
        found := stream_result(spotter, stream,, Allocator.{ counting, *a });
        if found.keyword detected = true;
        free_result(*found,, Allocator.{ counting, *b });
        expect_equal(a.live, 0);
        if detected break;
    }
    expect(detected);
    expect_equal(b.frees, 0);

    no_keywords := config;
    no_keywords.keywords_buf = "";
    silent, no_keywords_error := open_keyword_spotter(no_keywords);
    defer close(*silent);
    expect(contains(no_keywords_error, "no keywords"), no_keywords_error);
} @test

embedding_failures_say_why :: (t: *Test) {
    model := model_path(SPEAKER);
    if !file_exists(model) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", model));
    extractor, error := open_speaker_embedding_extractor(.{ model = model });
    defer close(*extractor);
    require(error == "");

    empty: [] float32;
    v, too_little := compute_embedding(extractor, empty, 16000);
    expect(contains(too_little, "too little"), too_little);
    expect_equal(v.count, 0);
    samples := float32.[0.1, 0.2];
    _, too_little = compute_embedding(extractor, samples, 16000);
    expect(contains(too_little, "too little"), too_little);
    _, zero_rate := compute_embedding(extractor, samples, 0);
    expect(contains(zero_rate, "sample rate"), zero_rate);
} @test

text_to_speech_failures_say_why :: (t: *Test) {
    voice := model_path(PIPER_DIR);
    if !file_exists(voice) skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", voice));
    tts, error := open_tts(tts_config_from_folder(voice));
    defer close(*tts);
    require(error == "");

    nothing, no_text := generate(tts, "");
    defer close(*nothing);
    expect(no_text != "");
    expect(!contains(no_text, "stderr"), no_text);

    wrong, no_speaker := generate(tts, "Hello there.", .{ speaker = 99 });
    defer close(*wrong);
    expect(contains(no_speaker, "speaker 99"), no_speaker);
    expect_equal(wrong.samples.count, 0);
} @test
