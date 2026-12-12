// Everything here runs with no model and no network.
#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "testkit";
#import "sherpa-onnx";

reports_the_pinned_versions :: (t: *Test) {
    expect_equal(sherpa_version(), "2.0.3");
    #if OS == .WINDOWS {
        // The onnxruntime binding's ONNX Runtime (see tests/linking.jai), which may be any 1.x from 1.28 on.
        version := sherpa_onnxruntime_version();
        parts := split(version, ".",, temp);
        require(parts.count == 3, tprint("ONNX Runtime version \"%\"", version));
        minor, ok := string_to_int(parts[1]);
        expect(parts[0] == "1" && ok && minor >= 28, tprint("ONNX Runtime % is older than the 1.28 sherpa-onnx 2.0.3 needs", version));
    } else {
        expect_equal(sherpa_onnxruntime_version(), "1.28.2");
    }
    expect(sherpa_git_sha1().count > 0);
} @test

// ---- WAV ----

// Bytes of a 16-bit mono WAV file written out by hand, so the reader is checked against the format and not against the
// writer. The values are the ones a reader must produce: sample / 32768.
handmade_wav :: (samples: [] s16, rate: u32) -> [] u8 {
    data := samples.count * 2;
    out: [] u8;
    out.count = 44 + data;
    out.data = talloc(out.count);
    put32 :: (out: [] u8, at: int, v: u32) {
        for 0..3 out[at + it] = cast,no_check(u8) (v >> cast(u32) (it * 8));
    }
    put16 :: (out: [] u8, at: int, v: u16) {
        for 0..1 out[at + it] = cast,no_check(u8) (v >> cast(u16) (it * 8));
    }
    memcpy(out.data, "RIFF".data, 4);
    put32(out, 4, cast(u32) (36 + data));
    memcpy(out.data + 8, "WAVEfmt ".data, 8);
    put32(out, 16, 16);
    put16(out, 20, 1);
    put16(out, 22, 1);
    put32(out, 24, rate);
    put32(out, 28, rate * 2);
    put16(out, 32, 2);
    put16(out, 34, 16);
    memcpy(out.data + 36, "data".data, 4);
    put32(out, 40, cast(u32) data);
    memcpy(out.data + 44, samples.data, data);
    return out;
}

reads_a_handmade_wav :: (t: *Test) {
    samples := s16.[0, 16384, -16384, 32767, -32768];
    wave, error := read_wave_from_memory(handmade_wav(samples, 8000));
    defer close(*wave);
    require(error == "");
    expect_equal(wave.sample_rate, 8000);
    require(wave.samples.count == samples.count);
    for samples assert_that(abs(wave.samples[it_index] - cast(float32) it / 32768), less_than(0.00001));
} @test

writes_the_standard_format :: (t: *Test) {
    samples := float32.[0, 0.5, -0.5];
    bytes := write_wave_to_memory(samples, 16000,, temp);
    expect_equal(bytes.count, 44 + 3 * 2);
    as_text := to_string(bytes.data, 4);
    expect_equal(as_text, "RIFF");
    expect_equal(to_string(bytes.data + 8, 4), "WAVE");
    rate := (cast(*u32) (bytes.data + 24)).*;
    expect_equal(rate, 16000);
    bits := (cast(*u16) (bytes.data + 34)).*;
    expect_equal(bits, 16);
    first := (cast(*s16) (bytes.data + 44)).*;
    expect_equal(first, 0);
    second := (cast(*s16) (bytes.data + 46)).*;
    expect(abs(cast(int) second - 16384) <= 1);
} @test

wav_round_trip_through_a_file :: (t: *Test) {
    dir := temp_dir(t);
    path := tprint("%/tone.wav", dir);
    rate: s32 = 16000;
    tone := NewArray(rate, float32);
    defer array_free(tone);
    for *tone it.* = 0.5 * sin(2 * PI * 440 * cast(float32) it_index / cast(float32) rate);

    require(write_wave(path, tone, rate) == "");
    wave, error := read_wave(path);
    defer close(*wave);
    require(error == "");
    expect_equal(wave.sample_rate, rate);
    require(wave.samples.count == tone.count);
    worst: float32;
    for tone worst = max_or_nan(worst, abs(wave.samples[it_index] - it));
    if !assert_that(worst, less_than(2.0 / 32768)) print("worst sample error %\n", worst);
} @test

close_is_safe_after_close :: (t: *Test) {
    samples := s16.[1, 2, 3];
    wave := read_wave_from_memory(handmade_wav(samples, 8000));
    close(*wave);
    expect_equal(wave.samples.count, 0);
    close(*wave);
} @test

wav_errors :: (t: *Test) {
    dir := temp_dir(t);
    wave, error := read_wave(tprint("%/missing.wav", dir));
    expect(error.count > 0);
    expect(wave.handle == null);
    close(*wave);

    junk := "this is certainly not a WAV file, not even close to one, and it goes on a while";
    bad:, error = read_wave_from_memory(cast([] u8) junk);
    expect(error.count > 0);

    samples := float32.[0, 0.5];
    expect(write_wave(tprint("%/no/such/folder/x.wav", dir), samples, 16000) != "");
} @test

multi_channel_round_trip :: (t: *Test) {
    path := tprint("%/stereo.wav", temp_dir(t));
    left := float32.[0.25, -0.25, 0.5, -0.5];
    right := float32.[-0.125, 0.125, 0, 0.75];
    channels: [2][] float32;
    channels[0] = left;
    channels[1] = right;
    require(write_wave_channels(path, channels, 22050) == "");

    wave, error := read_wave_channels(path);
    defer close(*wave);
    require(error == "");
    expect_equal(wave.sample_rate, 22050);
    require(wave.channels.count == 2);
    require(wave.channels[1].count == 4);
    for left assert_that(abs(wave.channels[0][it_index] - it), less_than(0.001));
    for right assert_that(abs(wave.channels[1][it_index] - it), less_than(0.001));

    too_short := float32.[0.25];
    channels[1] = too_short;
    expect(write_wave_channels(path, channels, 22050) != "");
} @test

// ---- Configs ----

touch :: (dir: string, names: ..string) {
    for names write_entire_file(tprint("%/%", dir, it), "");
}

config_strings_and_defaults_reach_c :: (t: *Test) {
    config: Offline_Recognizer_Config;
    config.model_config.sense_voice.model = "m.onnx";
    config.model_config.tokens = "tokens.txt";
    config.model_config.debug = true;
    config.model_config.num_threads = 3;
    config.hotwords_score = 2.5;

    c := to_c(config);
    expect_equal(to_string(c.model_config.sense_voice.model), "m.onnx");
    expect_equal(c.model_config.sense_voice.use_itn, 1); // defaults to on here
    expect_equal(to_string(c.model_config.tokens), "tokens.txt");
    expect_equal(c.model_config.debug, 1);
    expect_equal(c.model_config.num_threads, 3);
    expect_equal(c.hotwords_score, 2.5);
    expect_equal(c.feat_config.sample_rate, 16000);
    expect_equal(c.feat_config.feature_dim, 80);
    expect_equal(to_string(c.decoding_method), "greedy_search");
    expect_equal(to_string(c.model_config.provider), "cpu");
    expect_equal(to_string(c.model_config.whisper.task), "transcribe");
    expect(c.model_config.transducer.encoder == null); // unset stays null, which upstream treats as unset

    online: Online_Recognizer_Config;
    online.hotwords_buf = "hello";
    d := to_c(online);
    expect_equal(d.enable_endpoint, 1);
    expect_equal(d.hotwords_buf_size, 5);
    expect_equal(d.rule2_min_trailing_silence, 1.2);

    spot: Keyword_Spotter_Config;
    spot.keywords_buf = "abc";
    e := to_c(spot);
    expect_equal(e.keywords_buf_size, 3);
    expect_equal(e.keywords_threshold, 0.25);

    vad := vad_config_from_file("x/silero_vad.onnx");
    f := to_c(vad);
    expect_equal(to_string(f.silero_vad.model), "x/silero_vad.onnx");
    expect(f.ten_vad.model == null);
    expect_equal(vad_config_from_file("x/ten-vad.onnx").ten_vad.model, "x/ten-vad.onnx");

    tts: Tts_Config;
    tts.model.vits.model = "voice.onnx";
    g := to_c(tts);
    expect_equal(to_string(g.model.vits.model), "voice.onnx");
    expect_equal(g.max_num_sentences, 1);
} @test

folder_finds_a_transducer :: (t: *Test) {
    dir := temp_dir(t);
    touch(dir, "encoder-1.onnx", "encoder-1.int8.onnx", "decoder-1.onnx", "joiner-1.onnx", "joiner-1.int8.onnx", "tokens.txt", "README.md");

    config, error := offline_config_from_folder(dir);
    expect_equal(error, "");
    m := config.model_config;
    expect_equal(m.transducer.encoder, tprint("%/encoder-1.onnx", dir));
    expect_equal(m.transducer.decoder, tprint("%/decoder-1.onnx", dir)); // only the plain one exists
    expect_equal(m.transducer.joiner, tprint("%/joiner-1.onnx", dir));
    expect_equal(m.tokens, tprint("%/tokens.txt", dir));

    quantized := offline_config_from_folder(dir, prefer_int8 = true);
    expect_equal(quantized.model_config.transducer.encoder, tprint("%/encoder-1.int8.onnx", dir));
    expect_equal(quantized.model_config.transducer.decoder, tprint("%/decoder-1.onnx", dir)); // only the plain one exists

    online := online_config_from_folder(tprint("%/", dir)); // a trailing slash is fine
    expect_equal(online.model_config.transducer.joiner, tprint("%/joiner-1.onnx", dir));
    online = online_config_from_folder(dir, prefer_int8 = true);
    expect_equal(online.model_config.transducer.joiner, tprint("%/joiner-1.int8.onnx", dir));

    spotter := keyword_config_from_folder(dir);
    expect_equal(spotter.model_config.transducer.encoder, tprint("%/encoder-1.onnx", dir));
    spotter = keyword_config_from_folder(dir, prefer_int8 = true);
    expect_equal(spotter.model_config.transducer.encoder, tprint("%/encoder-1.int8.onnx", dir));
} @test

folder_finds_other_kinds :: (t: *Test) {
    base := temp_dir(t);
    named :: (base: string, name: string, files: ..string) -> string {
        dir := tprint("%/%", base, name);
        make_directory_if_it_does_not_exist(dir);
        touch(dir, ..files);
        return dir;
    }

    whisper := named(base, "sherpa-onnx-whisper-tiny.en", "tiny.en-encoder.int8.onnx", "tiny.en-decoder.int8.onnx", "tiny.en-tokens.txt");
    c, error := offline_config_from_folder(whisper);
    expect_equal(error, "");
    expect_equal(c.model_config.whisper.encoder, tprint("%/tiny.en-encoder.int8.onnx", whisper));
    expect_equal(c.model_config.tokens, tprint("%/tiny.en-tokens.txt", whisper));

    sense := named(base, "sherpa-onnx-sense-voice-zh-en", "model.onnx", "tokens.txt");
    c, error = offline_config_from_folder(sense);
    expect_equal(error, "");
    expect_equal(c.model_config.sense_voice.model, tprint("%/model.onnx", sense));

    paraformer := named(base, "sherpa-onnx-paraformer-zh", "model.int8.onnx", "tokens.txt");
    c, error = offline_config_from_folder(paraformer);
    expect_equal(c.model_config.paraformer.model, tprint("%/model.int8.onnx", paraformer));

    moonshine := named(base, "sherpa-onnx-moonshine", "preprocess.onnx", "encode.int8.onnx", "uncached_decode.int8.onnx", "cached_decode.int8.onnx", "tokens.txt");
    c, error = offline_config_from_folder(moonshine);
    expect_equal(error, "");
    expect_equal(c.model_config.moonshine.encoder, tprint("%/encode.int8.onnx", moonshine));
    expect_equal(c.model_config.moonshine.uncached_decoder, tprint("%/uncached_decode.int8.onnx", moonshine));
    expect_equal(c.model_config.moonshine.cached_decoder, tprint("%/cached_decode.int8.onnx", moonshine));

    streaming_ctc := named(base, "sherpa-onnx-streaming-zipformer-ctc", "ctc.onnx", "tokens.txt");
    d, online_error := online_config_from_folder(streaming_ctc);
    expect(online_error.count > 0); // the name "ctc.onnx" says nothing
    write_entire_file(tprint("%/model.onnx", streaming_ctc), "");
    d, online_error = online_config_from_folder(streaming_ctc);
    expect_equal(online_error, "");
    expect_equal(d.model_config.zipformer2_ctc.model, tprint("%/model.onnx", streaming_ctc));

    piper := named(base, "vits-piper-en", "en_US-amy-low.onnx", "tokens.txt", "lexicon-en-us.txt", "rule.fst", "date.fst");
    e, tts_error := tts_config_from_folder(piper);
    expect_equal(tts_error, "");
    expect_equal(e.model.vits.model, tprint("%/en_US-amy-low.onnx", piper));
    expect_equal(e.model.vits.lexicon, tprint("%/lexicon-en-us.txt", piper));
    expect(contains(e.rule_fsts, "rule.fst") && contains(e.rule_fsts, ",") && contains(e.rule_fsts, "date.fst"));

    both := named(base, "vits-piper-both", "voice.onnx", "voice.int8.onnx", "tokens.txt");
    voice := tts_config_from_folder(both);
    expect_equal(voice.model.vits.model, tprint("%/voice.onnx", both));
    voice = tts_config_from_folder(both, prefer_int8 = true);
    expect_equal(voice.model.vits.model, tprint("%/voice.int8.onnx", both));

    kokoro := named(base, "kokoro-en", "model.onnx", "voices.bin", "tokens.txt");
    e, tts_error = tts_config_from_folder(kokoro);
    expect_equal(tts_error, "");
    expect_equal(e.model.kokoro.voices, tprint("%/voices.bin", kokoro));

    spot := named(base, "kws", "encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt", "keywords.txt");
    f, spot_error := keyword_config_from_folder(spot);
    expect_equal(spot_error, "");
    expect_equal(f.keywords_file, tprint("%/keywords.txt", spot));
} @test

folder_problems_are_explained :: (t: *Test) {
    base := temp_dir(t);
    c, error := offline_config_from_folder(tprint("%/missing", base));
    expect(contains(error, "cannot read"), error);

    write_entire_file(tprint("%/encoder.onnx", base), "");
    write_entire_file(tprint("%/decoder.onnx", base), "");
    write_entire_file(tprint("%/joiner.onnx", base), "");
    c, error = offline_config_from_folder(base);
    expect(contains(error, "tokens"), error);

    empty := tprint("%/empty", base);
    make_directory_if_it_does_not_exist(empty);
    write_entire_file(tprint("%/notes.txt", empty), "");
    c, error = offline_config_from_folder(empty);
    expect(contains(error, "no model files"), error);
    d, tts_error := tts_config_from_folder(empty);
    expect(contains(tts_error, "no model files"), tts_error);

    onemodel := tprint("%/mystery", base);
    make_directory_if_it_does_not_exist(onemodel);
    touch(onemodel, "model.onnx", "tokens.txt");
    c, error = offline_config_from_folder(onemodel);
    expect(contains(error, "which kind"), error);
} @test

opening_without_models_gives_errors :: (t: *Test) {
    offline: Offline_Recognizer_Config;
    offline.model_config.transducer.encoder = "/no/such/encoder.onnx";
    offline.model_config.transducer.decoder = "/no/such/decoder.onnx";
    offline.model_config.transducer.joiner = "/no/such/joiner.onnx";
    offline.model_config.tokens = "/no/such/tokens.txt";
    a, error_a := open_recognizer(offline);
    expect(error_a.count > 0);
    expect(a.handle == null);
    close(*a);
    close(*a);

    online: Online_Recognizer_Config;
    online.model_config.tokens = "/no/such/tokens.txt";
    b, error_b := open_recognizer(online);
    expect(error_b.count > 0);
    close(*b);

    spotting: Keyword_Spotter_Config;
    c, error_c := open_keyword_spotter(spotting);
    expect(error_c.count > 0);
    close(*c);

    d, error_d := open_vad(vad_config_from_file("/no/such/silero_vad.onnx"));
    expect(error_d.count > 0);
    close(*d);

    voice: Tts_Config;
    voice.model.vits.model = "/no/such/voice.onnx";
    voice.model.vits.tokens = "/no/such/tokens.txt";
    e, error_e := open_tts(voice);
    expect(error_e.count > 0);
    close(*e);

    f, error_f := open_speaker_embedding_extractor(.{ model = "/no/such/speaker.onnx" });
    expect(error_f.count > 0);
    close(*f);
} @test

// Loading fails with a C++ exception thrown and caught inside the archive, so this also shows that the private C++ runtime
// can unwind.
corrupt_models_give_errors :: (t: *Test) {
    dir := temp_dir(t);
    junk := "this is not an ONNX model";
    write_entire_file(tprint("%/silero_vad.onnx", dir), junk);
    a, error_a := open_vad(vad_config_from_file(tprint("%/silero_vad.onnx", dir)));
    expect(error_a.count > 0);
    expect(a.handle == null);

    write_entire_file(tprint("%/encoder.onnx", dir), junk);
    write_entire_file(tprint("%/decoder.onnx", dir), junk);
    write_entire_file(tprint("%/joiner.onnx", dir), junk);
    write_entire_file(tprint("%/tokens.txt", dir), "a 0\nb 1\n");
    config, config_error := offline_config_from_folder(dir);
    expect_equal(config_error, "");
    b, error_b := open_recognizer(config);
    expect(error_b.count > 0);
    expect(b.handle == null);
} @test

// ---- Resampling ----

upward_crossings :: (samples: [] float32) -> int {
    n := 0;
    for 1..samples.count - 1 if samples[it - 1] < 0 && samples[it] >= 0 n += 1;
    return n;
}

resampling_keeps_the_pitch :: (t: *Test) {
    in_rate: s32 = 16000;
    out_rate: s32 = 8000;
    tone := NewArray(in_rate, float32);
    defer array_free(tone);
    for *tone it.* = 0.5 * sin(2 * PI * 440 * cast(float32) it_index / cast(float32) in_rate);

    r, error := open_resampler(in_rate, out_rate);
    defer close(*r);
    require(error == "");
    out := resample(r, tone, flush = true,, temp);
    expect(abs(out.count - 8000) <= 2, tprint("% samples", out.count));
    crossings := upward_crossings(out);
    expect(abs(crossings - 440) <= 2, tprint("% cycles in a second", crossings));

    peak: float32;
    for out peak = max_or_nan(peak, abs(it));
    if !assert_that(abs(peak - 0.5), less_than(0.05)) print("peak %\n", peak);

    bad, bad_error := open_resampler(0, 8000);
    expect(bad_error.count > 0);
    close(*bad);
} @test

// ---- Speakers ----

speaker_manager_with_made_up_embeddings :: (t: *Test) {
    m, error := open_speaker_manager(4);
    defer close(*m);
    require(error == "");

    alice := float32.[1, 0, 0, 0];
    alice_close := float32.[0.95, 0.1, 0, 0];
    bob := float32.[0, 1, 0, 0];
    stranger := float32.[0, 0, 1, 0];
    short := float32.[1, 0];

    expect_equal(add_speaker(m, "alice", alice), "");
    expect_equal(add_speaker(m, "bob", bob), "");
    expect(add_speaker(m, "wrong-size", short) != "");
    expect_equal(num_speakers(m), 2);
    expect(has_speaker(m, "alice"));
    expect(!has_speaker(m, "carol"));

    names := all_speakers(m,, temp);
    require(names.count == 2);
    expect(array_find(names, "alice") && array_find(names, "bob"));

    expect_equal(search_speaker(m, alice_close,, temp), "alice");
    expect_equal(search_speaker(m, bob,, temp), "bob");
    expect_equal(search_speaker(m, stranger,, temp), "");
    expect_equal(search_speaker(m, short,, temp), "");

    expect(verify_speaker(m, "alice", alice_close));
    expect(!verify_speaker(m, "bob", alice_close));
    expect(!verify_speaker(m, "alice", short));

    between := float32.[0.8, 0.6, 0, 0];
    matches := best_speakers(m, between, threshold = 0.1, count = 5,, temp);
    require(matches.count == 2);
    expect_equal(matches[0].name, "alice");
    expect_equal(matches[1].name, "bob");
    if !assert_that(abs(matches[0].score - 0.8), less_than(0.01)) print("score %\n", matches[0].score);

    // Its cosine with alice is 0.8, and that's what the threshold is compared with.
    expect(verify_speaker(m, "alice", between, 0.75));
    expect(!verify_speaker(m, "alice", between, 0.85));

    samples: [2][] float32;
    samples[0] = alice;
    samples[1] = alice_close;
    expect_equal(add_speaker(m, "alice-averaged", samples), "");
    expect(verify_speaker(m, "alice-averaged", alice));

    expect(remove_speaker(m, "bob"));
    expect(!has_speaker(m, "bob"));
    expect_equal(num_speakers(m), 2);
} @test
