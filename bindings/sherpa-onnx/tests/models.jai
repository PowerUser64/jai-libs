// Real inference against small models. Each test skips itself, saying so, if its model is not there. Get them with
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model all
// Set SHERPA_ONNX_MODELS to use a folder other than models/. With JAI_LIBS_REQUIRE_TEST_MODELS set, as in CI, a missing model is
// a failure, so that a run can't pass by skipping.
//
// Expected transcripts: test_wavs/trans.txt, which ships with the models. For exact comparisons of the streaming model, the
// output of upstream's own release binary (bin/sherpa-onnx), with the words it gets wrong.
#import "Basic";
#import "Math";
#import "String";
#import "File_Utilities";
#import "Extensions/Testing";
#import "sherpa-onnx";

TRANSCRIPT_0 :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS";
STREAMING_0 :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROFFELS";

// The voice, with the tests' own lexicon, which has the words they say, and with no randomness. By default a voice says each
// word a little differently every time, so a recognizer mishears one now and then, and a test of the words would fail by
// chance: 8 of 60 times with this sentence, with upstream's own programs. The C API takes 0 for "the default", so this is a
// number too small to change anything: upstream's program gives the same file for 1e-20 as for 0.
// [the_default_voice_is_random_but_sound] uses the default.
voice_config :: (folder: string) -> Tts_Config, error: string {
    config, error := tts_config_from_folder(folder);
    config.model.vits.lexicon = tprint("%/lexicon.txt", #filepath);
    config.model.vits.noise_scale = 1.0e-20;
    config.model.vits.noise_scale_w = 1.0e-20;
    return config, error;
}

// What's said in a clip, by test_wavs/trans.txt, which upstream publishes with the models.
published :: (clips: string, name: string) -> string {
    text, ok := read_entire_file(tprint("%/test_wavs/trans.txt", clips),, temp);
    if !ok return "";
    for split(text, "\n",, temp) {
        if begins_with(it, tprint("%.wav ", name)) return trim(slice(it, name.count + 5, it.count - name.count - 5));
    }
    return "";
}

// The letters alone, as capitals: "for ever" and "FOREVER" are the same, and so are texts with and without punctuation.
letters :: (text: string) -> string {
    out: [..] u8;
    out.allocator = temp;
    for 0..text.count - 1 {
        c := text[it];
        if c >= #char "a" && c <= #char "z" c -= 32;
        if c >= #char "A" && c <= #char "Z" array_add(*out, c);
    }
    return .{ out.count, out.data };
}

// The streaming model in 32-bit floats, as the default is: see "Against the published transcripts" below.
exact_online_config :: (t: *Test) -> Online_Recognizer_Config #expand {
    folder := model_path(ONLINE_DIR);
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder));
    config, config_error := online_config_from_folder(folder);
    require(config_error == "");
    require(ends_with(config.model_config.transducer.encoder, "encoder-epoch-99-avg-1.onnx"));
    return config;
}

offline_transcribes_exactly :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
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
    // Upstream's program, on this clip alone.
    expect_times(result.timestamps, float32.[0.00, 0.64, 0.76, 0.84, 1.08, 1.36, 1.44, 1.56, 1.72, 1.84, 1.96, 2.04, 2.20, 2.32, 2.36, 2.44, 2.60, 2.76, 3.04, 3.24, 3.40, 3.52, 3.72, 4.04, 4.20, 4.28, 4.48, 4.64, 4.80, 4.84, 4.96, 5.00, 5.28, 5.40, 5.52, 5.60, 5.76, 5.92, 6.08], 0.09);
    last := result.timestamps[result.timestamps.count - 1];
    seconds := cast(float32) wave.samples.count / cast(float32) wave.sample_rate;
    if !assert_that(last, greater_than(0.5 * seconds)) || !assert_that(last, at_most(seconds)) print("last token at % of %\n", last, seconds);
    expect(contains(result.json, "\"text\""));
} @test

offline_handles_other_rates_and_batches :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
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
    config := exact_online_config(t);
    folder := model_path(ONLINE_DIR);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");

    wave := read_wave(tprint("%/test_wavs/0.wav", folder));
    defer close(*wave);

    Seen :: struct {
        partials: int;
        finals: int;
        texts: [..] string;
    }
    seen: Seen;
    seen.texts.allocator = temp;
    text := transcribe_streaming(recognizer, wave.samples, wave.sample_rate, *seen, (seen: *Seen, text: string, is_final: bool) {
        if is_final seen.finals += 1;
        else seen.partials += 1;
        if !is_final array_add(*seen.texts, copy_string(text,, temp));
    },, temp);
    expect_equal(text, STREAMING_0);
    expect(seen.partials > 3, tprint("% partial results", seen.partials));
    expect_equal(seen.finals, 1);

    // The partial texts are what the stream says after each tenth of a second, when it has changed, and only ever grow.
    by_hand := create_stream(recognizer);
    defer close(*by_hand);
    accept_silence(by_hand, wave.sample_rate);
    step := wave.sample_rate / 10;
    at, changes := 0, 0;
    before := "";
    while at < wave.samples.count {
        piece := wave.samples;
        piece.data += at;
        piece.count = min(step, wave.samples.count - at);
        at += piece.count;
        accept_waveform(by_hand, piece, wave.sample_rate);
        decode_ready(recognizer, by_hand);
        now := stream_result(recognizer, by_hand,, temp).text;
        if now == before continue;
        expect(begins_with(now, before), tprint("\"%\" became \"%\"", before, now));
        before = now;
        if changes < seen.texts.count expect_equal(seen.texts[changes], now);
        changes += 1;
    }
    expect_equal(seen.texts.count, changes);

    // One chunk or many, the words are the same.
    stream := create_stream(recognizer);
    defer close(*stream);
    accept_silence(stream, wave.sample_rate);
    accept_waveform(stream, wave.samples, wave.sample_rate);
    input_finished(stream, wave.sample_rate);
    decode_ready(recognizer, stream);
    expect_equal(stream_result(recognizer, stream,, temp).text, text);
} @test

voice_activity_finds_the_speech :: (t: *Test) {
    model := model_path(VAD_FILE);
    need_model(t, model);
    clips := clips_path();
    need_model(t, clips);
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

speakers_are_told_apart :: (t: *Test) {
    model := model_path(SPEAKER);
    need_model(t, model);
    clips := clips_path();
    need_model(t, clips);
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

    // Every 16th value that upstream's C example gives for 0.wav and 1.wav, with its release's library (2.0.3, linux-x64). The
    // largest of all is 0.27 and 0.30.
    UPSTREAM_ONE :: float32.[-0.061014, 0.090433, 0.016230, 0.096870, 0.055973, -0.024997, 0.029543, -0.013528, -0.086615, 0.085934, -0.123046, -0.059707, -0.001996, 0.070167, 0.137272, -0.070269];
    UPSTREAM_TWO :: float32.[-0.053113, 0.050245, 0.021420, -0.033401, -0.075186, -0.026528, 0.100210, 0.045832, -0.011155, 0.013102, -0.082913, 0.009959, -0.129723, 0.049119, -0.108822, -0.149874];
    require(dim == 256);
    for UPSTREAM_ONE expect(within(one[it_index * 16], it, 0.002), tprint("value % is %, not %", it_index * 16, one[it_index * 16], it));
    for UPSTREAM_TWO expect(within(two[it_index * 16], it, 0.002), tprint("value % is %, not %", it_index * 16, two[it_index * 16], it));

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
    need_model(t, voice);
    ears := model_path(OFFLINE_DIR);
    need_model(t, ears);
    config, config_error := voice_config(voice);
    require(config_error == "");
    tts, error := open_tts(config);
    defer close(*tts);
    require(error == "");
    expect_equal(sample_rate(tts), 22050); // As the voice's own .onnx.json says.
    expect_equal(num_speakers(tts), 1);

    SENTENCE :: "The quick brown fox jumps over the lazy dog.";

    Progress :: struct {
        calls: int;
        samples: int;
        last: float32;
        heard: [..] float32;
    }
    progress: Progress;
    audio, generate_error := generate(tts, SENTENCE, *progress, (p: *Progress, chunk: [] float32, done: float32) -> bool {
        p.calls += 1;
        p.samples += chunk.count;
        for chunk array_add(*p.heard, it);
        p.last = done;
        return true;
    });
    defer close(*audio);
    require(generate_error == "");
    expect_equal(audio.sample_rate, 22050);
    seconds := cast(float32) audio.samples.count / 22050;
    if !assert_that(seconds, greater_than(1)) || !assert_that(seconds, less_than(6)) print("% seconds of speech\n", seconds);
    expect(progress.calls >= 1);
    expect_equal(progress.samples, audio.samples.count);
    require(progress.heard.count == audio.samples.count);
    expect(memcmp(progress.heard.data, audio.samples.data, audio.samples.count * size_of(float32)) == 0);
    array_free(progress.heard);
    if !assert_that(abs(progress.last - 1), less_than(0.01)) print("progress ended at %\n", progress.last);

    config_ears := offline_config_from_folder(ears);
    recognizer, recognizer_error := open_recognizer(config_ears);
    defer close(*recognizer);
    require(recognizer_error == "");
    heard := transcribe(recognizer, audio.samples, audio.sample_rate,, temp);
    expect_equal(heard, "THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG");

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
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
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
    need_model(t, folder);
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
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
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
    need_model(t, folder);
    online := online_config_from_folder(folder);
    online.decoding_method = "nope";
    recognizer, online_bad_method := open_recognizer(online);
    defer close(*recognizer);
    expect(contains(online_bad_method, "decoding_method"), online_bad_method);
} @test

// Everything a result holds goes back to the allocator it came from, whichever is current at the free.
results_free_under_any_allocator :: (t: *Test) {
    offline_folder := model_path(OFFLINE_DIR);
    need_model(t, offline_folder);
    online_folder := model_path(ONLINE_DIR);
    need_model(t, online_folder);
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
    need_model(t, model);
    clips := clips_path();
    need_model(t, clips);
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

embedding_failures_say_why :: (t: *Test) {
    model := model_path(SPEAKER);
    need_model(t, model);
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
    need_model(t, voice);
    tts, error := open_tts(voice_config(voice));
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

// ---- Against the published transcripts, and upstream's own programs ----
//
// "Upstream's program" is one from sherpa-onnx-v2.0.3-linux-x64-shared.tar.bz2, its release (SHA-256 615b1bf0...), run on these
// clips with these models, one clip to a run, at its defaults unless it says so here. Its times have steps of 0.04 s.
//
// The models are in 32-bit floats, but for Whisper and keywords, which are here as int8 alone. The int8 streaming model's text
// isn't compared with anything: it depends on the computer. For 0.wav it gave BROFFALS in place of BROFFELS on one of GitHub's
// linux-x64 runners (run 48943051679), and lost the first three words on one of its Windows runners (run 48947589564), where the
// same files had given them before. The processor is the likely cause, and hasn't been shown to be: see the README.

// What they hear isn't compared, for the reason above: only that they're the ones asked for, and that they hear something.
int8_models_are_used_when_asked_for :: (t: *Test) {
    offline_folder := model_path(OFFLINE_DIR);
    need_model(t, offline_folder);
    online_folder := model_path(ONLINE_DIR);
    need_model(t, online_folder);
    wave := read_wave(tprint("%/test_wavs/0.wav", offline_folder));
    defer close(*wave);

    offline := offline_config_from_folder(offline_folder, prefer_int8 = true);
    expect(ends_with(offline.model_config.transducer.encoder, "encoder-epoch-99-avg-1.int8.onnx"));
    recognizer, error := open_recognizer(offline);
    defer close(*recognizer);
    require(error == "");
    expect(transcribe(recognizer, wave,, temp).count > 0);

    online := online_config_from_folder(online_folder, prefer_int8 = true);
    expect(ends_with(online.model_config.transducer.encoder, "encoder-epoch-99-avg-1.int8.onnx"));
    streaming, streaming_error := open_recognizer(online);
    defer close(*streaming);
    require(streaming_error == "");
    Calls :: struct {
        count: int;
    }
    calls: Calls;
    text := transcribe_streaming(streaming, wave.samples, wave.sample_rate, *calls, (calls: *Calls, text: string, is_final: bool) {
        calls.count += 1;
    },, temp);
    expect(text.count > 0);
    expect(calls.count > 1);
} @test

offline_matches_the_published_transcripts :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
    for method: string.["greedy_search", "modified_beam_search"] {
        config := offline_config_from_folder(folder);
        config.decoding_method = method;
        recognizer, error := open_recognizer(config);
        defer close(*recognizer);
        require(error == "");
        for name: string.["0", "1", "8k"] {
            said := published(folder, name);
            require(said.count > 60);
            wave := read_wave(tprint("%/test_wavs/%.wav", folder, name));
            defer close(*wave);
            heard := transcribe(recognizer, wave,, temp);
            expect(letters(heard) == letters(said), tprint("% heard %.wav as: %", method, name, heard));
        }
    }
} @test

// Hotwords can only be seen to work where they change something, so this one asks for a wrong word. Upstream's program, with
// the same hotword and score, writes it too.
offline_hotwords_change_what_is_written :: (t: *Test) {
    folder := model_path(OFFLINE_DIR);
    need_model(t, folder);
    need_model(t, tprint("%/encoder-epoch-99-avg-1.onnx", folder)); // Not only the int8 one, as fetch_model once gave.
    config := offline_config_from_folder(folder);
    config.decoding_method = "modified_beam_search";
    config.hotwords_score = 4;
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    wave := read_wave(tprint("%/test_wavs/0.wav", folder));
    defer close(*wave);
    expect_equal(transcribe(recognizer, wave,, temp), TRANSCRIPT_0);

    stream, stream_error := create_stream(recognizer, "▁B RO FF EL S");
    defer close(*stream);
    require(stream_error == "");
    require(accept_waveform(*stream, wave.samples, wave.sample_rate) == "");
    require(decode(recognizer, stream) == "");
    expect_equal(stream_result(stream,, temp).text, STREAMING_0);
} @test

whisper_matches_the_published_transcripts :: (t: *Test) {
    folder := model_path("sherpa-onnx-whisper-tiny.en");
    need_model(t, folder);
    clips := clips_path();
    need_model(t, clips);
    config, config_error := offline_config_from_folder(folder);
    require(config_error == "");
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    for name: string.["0", "1"] {
        wave := read_wave(tprint("%/test_wavs/%.wav", clips, name));
        defer close(*wave);
        heard := transcribe(recognizer, wave,, temp);
        // Whisper writes American English.
        said := replace(published(clips, name), "DISHONOURED", "DISHONORED",, temp);
        require(said.count > 60);
        expect(letters(heard) == letters(said), tprint("heard %.wav as: %", name, heard));
    }
} @test

// Upstream's program heard 1.wav without its first word, and 8k.wav from the second letter on.
STREAMING_1 :: "AS A DIRECT CONSEQUENCE OF THE SIN WHICH MAN THUS PUNISHED HAD GIVEN HER A LOVELY CHILD WHOSE PLACE WAS ON THAT SAME DISHONORED BOSOM TO CONNECT HER PARENT FOREVER WITH THE RACE AND DESCENT OF MORTALS AND TO BE FINALLY A BLESSED SOUL IN HEAVEN";
STREAMING_8K :: "T THESE THOUGHTS AFFECTED HESTER PRYNNE LESS WITH HOPE THAN APPREHENSION";

streaming_matches_upstream_on_every_clip :: (t: *Test) {
    config := exact_online_config(t);
    folder := model_path(ONLINE_DIR);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    names := string.["0", "1", "8k"];
    texts := string.[STREAMING_0, STREAMING_1, STREAMING_8K];
    for names {
        wave := read_wave(tprint("%/test_wavs/%.wav", folder, it));
        defer close(*wave);
        stream, stream_error := create_stream(recognizer);
        defer close(*stream);
        require(stream_error == "");
        require(accept_silence(stream, wave.sample_rate) == "");
        require(accept_waveform(stream, wave.samples, wave.sample_rate) == "");
        require(input_finished(stream, wave.sample_rate) == "");
        require(decode_ready(recognizer, stream) == "");
        result := stream_result(recognizer, stream,, temp);
        expect_equal(result.text, texts[it_index]);
        if it_index == 0 expect_times(result.timestamps, STREAMING_0_TIMES, 0.09);
        // Upstream prints each word's beginning as a space, so its tokens make the text.
        expect_equal(result.tokens.count, result.timestamps.count);
        expect_equal(trim(join(..result.tokens,, temp)), texts[it_index]);
    }
} @test

STREAMING_0_TIMES :: float32.[1.28, 1.52, 1.64, 1.72, 2.00, 2.24, 2.28, 2.40, 2.56, 2.68, 2.80, 2.84, 3.00, 3.12, 3.16, 3.24, 3.40, 3.60, 3.88, 4.16, 4.24, 4.36, 4.64, 4.92, 5.12, 5.16, 5.36, 5.48, 5.76, 5.80, 5.84, 5.88, 6.08, 6.20, 6.44, 6.48, 6.60, 6.68, 6.96];

// The three clips decoded side by side, with a stream that has no audio among them, which `decode` has to leave out.
streaming_batch_matches_upstream :: (t: *Test) {
    config := exact_online_config(t);
    folder := model_path(ONLINE_DIR);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    names := string.["0", "", "1", "8k"];
    texts := string.[STREAMING_0, "", STREAMING_1, STREAMING_8K];

    streams: [4] Online_Stream;
    defer for *streams close(it);
    for names {
        stream_error: string;
        streams[it_index], stream_error = create_stream(recognizer);
        require(stream_error == "");
        if !it continue;
        wave := read_wave(tprint("%/test_wavs/%.wav", folder, it));
        defer close(*wave);
        require(accept_silence(streams[it_index], wave.sample_rate) == "");
        require(accept_waveform(streams[it_index], wave.samples, wave.sample_rate) == "");
        require(input_finished(streams[it_index], wave.sample_rate) == "");
    }
    // The longest clip needs the most steps. If every step served every stream, the others are done by then too.
    while is_ready(recognizer, streams[2]) require(decode(recognizer, streams) == "");
    for streams {
        expect(!is_ready(recognizer, it), tprint("stream % was left behind", it_index));
        expect_equal(stream_result(recognizer, it,, temp).text, texts[it_index]);
    }
} @test

// Two clips with three seconds of silence between: one utterance ends there, and the next begins with nothing of the first.
streaming_tells_utterances_apart :: (t: *Test) {
    config := exact_online_config(t);
    folder := model_path(ONLINE_DIR);
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    first := read_wave(tprint("%/test_wavs/0.wav", folder));
    second := read_wave(tprint("%/test_wavs/1.wav", folder));
    defer close(*first);
    defer close(*second);
    require(first.sample_rate == 16000 && second.sample_rate == 16000);
    gap := 3 * 16000;
    audio := NewArray(first.samples.count + gap + second.samples.count, float32);
    defer array_free(audio);
    memcpy(audio.data, first.samples.data, first.samples.count * size_of(float32));
    memcpy(audio.data + first.samples.count + gap, second.samples.data, second.samples.count * size_of(float32));

    Finals :: struct {
        texts: [..] string;
    }
    finals: Finals;
    finals.texts.allocator = temp;
    all := transcribe_streaming(recognizer, audio, 16000, *finals, (finals: *Finals, text: string, is_final: bool) {
        if is_final && text array_add(*finals.texts, copy_string(text,, temp));
    },, temp);
    require(finals.texts.count == 2);
    expect_equal(finals.texts[0], STREAMING_0);
    // After the first utterance it hears the second one's first word too, which it misses in the clip alone. So this is
    // against what's said, in the model's American spelling.
    said := replace(published(folder, "1"), "DISHONOURED", "DISHONORED",, temp);
    require(said.count > 60);
    expect(letters(finals.texts[1]) == letters(said), finals.texts[1]);
    expect_equal(all, tprint("% %", finals.texts[0], finals.texts[1]));
} @test

// With beam search and no hotwords, upstream's program hears BRAFFLS. With this hotword, it hears what's said.
streaming_hotwords_correct_a_word :: (t: *Test) {
    config := exact_online_config(t);
    folder := model_path(ONLINE_DIR);
    config.decoding_method = "modified_beam_search";
    config.hotwords_score = 6;
    recognizer, error := open_recognizer(config);
    defer close(*recognizer);
    require(error == "");
    wave := read_wave(tprint("%/test_wavs/0.wav", folder));
    defer close(*wave);

    hear :: (recognizer: Online_Recognizer, stream: Online_Stream, wave: Sherpa_Wave) -> string {
        accept_silence(stream, wave.sample_rate);
        accept_waveform(stream, wave.samples, wave.sample_rate);
        input_finished(stream, wave.sample_rate);
        decode_ready(recognizer, stream);
        text := stream_result(recognizer, stream,, temp).text;
        return text;
    }
    plain, plain_error := create_stream(recognizer);
    defer close(*plain);
    require(plain_error == "");
    expect_equal(hear(recognizer, plain, wave), "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BRAFFLS");

    helped, helped_error := create_stream(recognizer, "▁B RO TH EL S");
    defer close(*helped);
    require(helped_error == "");
    expect_equal(hear(recognizer, helped, wave), published(folder, "0"));
} @test

// Upstream's sherpa-onnx-vad said 0.574 to 6.624 for 0.wav, and 0.318 to 16.704 for 1.wav.
voice_activity_matches_upstream :: (t: *Test) {
    model := model_path(VAD_FILE);
    need_model(t, model);
    clips := clips_path();
    need_model(t, clips);
    vad, error := open_vad(vad_config_from_file(model));
    defer close(*vad);
    require(error == "");

    names := string.["0", "1"];
    starts := float32.[0.574, 0.318];
    ends := float32.[6.624, 16.704];
    for names {
        wave := read_wave(tprint("%/test_wavs/%.wav", clips, it));
        defer close(*wave);
        segments := find_speech(vad, wave.samples,, temp);
        require(segments.count == 1);
        from := cast(float32) segments[0].start / 16000;
        to := cast(float32) (segments[0].start + segments[0].samples.count) / 16000;
        expect(within(from, starts[it_index], 0.05), tprint("%.wav: speech from %, not %", it, from, starts[it_index]));
        expect(within(to, ends[it_index], 0.05), tprint("%.wav: speech to %, not %", it, to, ends[it_index]));
        // What it hands back is that part of the clip.
        expect(memcmp(segments[0].samples.data, wave.samples.data + segments[0].start, (segments[0].samples.count - 1600) * size_of(float32)) == 0);
    }

    // Live: quiet, then speech, then quiet again.
    quiet := NewArray(2 * 16000, float32);
    defer array_free(quiet);
    speech := read_wave(tprint("%/test_wavs/0.wav", clips));
    defer close(*speech);
    part := speech.samples;
    part.count = 3 * 16000;
    require(accept_waveform(vad, quiet) == "");
    expect(!is_speech(vad));
    require(accept_waveform(vad, part) == "");
    expect(is_speech(vad));
    require(accept_waveform(vad, quiet) == "");
    expect(!is_speech(vad));
    reset(vad);
} @test

// The voice at its own settings, which are random: what holds each time is that it's speech of a sensible length and level.
the_default_voice_is_random_but_sound :: (t: *Test) {
    voice := model_path(PIPER_DIR);
    need_model(t, voice);
    config := voice_config(voice);
    config.model.vits.noise_scale = 0;
    config.model.vits.noise_scale_w = 0;
    tts, error := open_tts(config);
    defer close(*tts);
    require(error == "");
    audio, generate_error := generate(tts, "The quick brown fox jumps over the lazy dog.");
    defer close(*audio);
    require(generate_error == "");
    seconds := cast(float32) audio.samples.count / 22050;
    expect(within(seconds, 3, 1.5), tprint("% seconds", seconds));

    wrong := 0;
    sum: float64;
    for audio.samples {
        if !within(it, 0, 1.01) wrong += 1; // A NaN or an infinity is also outside.
        else sum += cast(float64) it * it;
    }
    expect_equal(wrong, 0);
    level := cast(float32) sqrt(sum / cast(float64) audio.samples.count);
    expect(within(level, 0.15, 0.14), tprint("level %", level));
} @test
