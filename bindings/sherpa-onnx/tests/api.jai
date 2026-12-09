// The API's own rules: lifetime, allocators, names, and failing clearly. Everything here runs with no model.
#import "Basic";
#import "File";
#import "Pool";
#import "String";
#import "Extensions/Testing";
#import "sherpa-onnx";

// None of these may clash with what a plain import brings in: each of them used to, or nearly. A program can't declare a
// name that an import exports, so this failing to compile is the failure.
C :: "my own C";

Resampler :: struct {
    mine: int;
}

Wave :: struct {
    mine: int;
}

Audio :: struct {
    mine: int;
}

version :: () -> string {
    return "my own version";
}

generic_names_stay_free :: (t: *Test) {
    expect_equal(C, "my own C");
    expect_equal(version(), "my own version");
    expect_equal(Resampler.{ 1 }.mine + Wave.{ 2 }.mine + Audio.{ 3 }.mine, 6);
} @test

// The raw API is one import away, and it's the module the wrapper uses: handles pass straight to it.
Raw :: #import "sherpa-onnx/c";

raw_api_takes_our_handles :: (t: *Test) {
    expect_equal(to_string(Raw.GetVersionStr()), sherpa_version());
    manager, error := open_speaker_manager(4);
    defer close(*manager);
    require(error == "");
    expect_equal(Raw.SpeakerEmbeddingManagerDim(manager.handle), 4);
} @test

// ---- Allocators ----

Counts :: struct {
    allocs: int;
    frees: int;
    live: int;
}

counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    c := cast(*Counts) data;
    if mode == .ALLOCATE {
        c.allocs += 1;
        c.live += 1;
    } else if mode == .FREE && old_memory {
        c.frees += 1;
        c.live -= 1;
    } else if mode == .RESIZE {
        if !old_memory {
            c.allocs += 1;
            c.live += 1;
        }
    }
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}

stereo_file :: (t: *Test) -> string {
    path := tprint("%/stereo.wav", temp_dir(t));
    left := float32.[0.25, -0.25];
    right := float32.[-0.125, 0.125];
    channels: [2][] float32;
    channels[0] = left;
    channels[1] = right;
    error := write_wave_channels(path, channels, 22050);
    assert(error == "", error);
    return path;
}

// The bug: open under one allocator, close under another. This one gave the list to the wrong allocator.
channels_go_back_to_their_allocator :: (t: *Test) {
    path := stereo_file(t);
    a: Counts;
    b: Counts;
    wave, error := read_wave_channels(path,, Allocator.{ counting, *a });
    require(error == "");
    expect_equal(a.allocs, 1);
    close(*wave,, Allocator.{ counting, *b });
    expect_equal(a.frees, 1);
    expect_equal(a.live, 0);
    expect_equal(b.frees, 0);
    expect_equal(wave.channels.count, 0);
    expect(wave.handle == null);
    close(*wave,, Allocator.{ counting, *b });
    expect_equal(b.frees, 0);
} @test

// The same bug as it reached people: this aborted in the default allocator, as ffmpeg's close_media did.
channels_opened_from_a_pool_close_outside_it :: (t: *Test) {
    path := stereo_file(t);
    pool: Pool;
    set_allocators(*pool);
    defer release(*pool);
    wave, error := read_wave_channels(path,, Allocator.{ pool_allocator_proc, *pool });
    require(error == "");
    expect_equal(wave.channels.count, 2);
    close(*wave);
} @test

channels_from_temporary_storage_close_fine :: (t: *Test) {
    wave, error := read_wave_channels(stereo_file(t),, temp);
    require(error == "");
    close(*wave);
} @test

returned_data_comes_from_the_context :: (t: *Test) {
    a: Counts;
    from_a := Allocator.{ counting, *a };
    samples := float32.[0, 0.5, -0.5, 0.25];

    bytes := write_wave_to_memory(samples, 16000,, from_a);
    expect_equal(a.live, 1);
    array_free(bytes,, from_a);
    expect_equal(a.live, 0);

    resampler, error := open_resampler(16000, 8000);
    defer close(*resampler);
    require(error == "");
    second := NewArray(16000, float32);
    defer array_free(second);
    out := resample(resampler, second, flush = true,, from_a);
    expect(out.count > 0);
    expect_equal(a.live, 1);
    array_free(out,, from_a);
    expect_equal(a.live, 0);

    manager:, error = open_speaker_manager(2);
    defer close(*manager);
    require(error == "");
    alice := float32.[1, 0];
    bob := float32.[0, 1];
    expect_equal(add_speaker(manager, "alice", alice), "");
    expect_equal(add_speaker(manager, "bob", bob), "");

    // One allocation each, so that plain array_free releases the text with the array.
    names := all_speakers(manager,, from_a);
    require(names.count == 2);
    expect(array_find(names, "alice") && array_find(names, "bob"));
    expect_equal(a.live, 1);
    array_free(names,, from_a);
    expect_equal(a.live, 0);

    between := float32.[0.8, 0.6];
    matches := best_speakers(manager, between, 0.1, 5,, from_a);
    require(matches.count == 2);
    expect_equal(matches[0].name, "alice");
    expect_equal(matches[1].name, "bob");
    expect_equal(a.live, 1);
    array_free(matches,, from_a);
    expect_equal(a.live, 0);

    name := search_speaker(manager, alice,, from_a);
    expect_equal(name, "alice");
    expect_equal(a.live, 1);
    free(name,, from_a);
    expect_equal(a.live, 0);
} @test

// ---- Zero values ----

everything_closes_when_zero_and_twice :: (t: *Test) {
    close_twice :: (x: $T) {
        y := x;
        close(*y);
        close(*y);
    }
    close_twice(Sherpa_Wave.{});
    close_twice(Multi_Channel_Wave.{});
    close_twice(Offline_Recognizer.{});
    close_twice(Offline_Stream.{});
    close_twice(Online_Recognizer.{});
    close_twice(Online_Stream.{});
    close_twice(Keyword_Spotter.{});
    close_twice(Vad.{});
    close_twice(Tts.{});
    close_twice(Sherpa_Audio.{});
    close_twice(Speaker_Embedding_Extractor.{});
    close_twice(Speaker_Manager.{});
    close_twice(Sherpa_Resampler.{});

    offline: Offline_Result;
    free_result(*offline);
    online: Online_Result;
    free_result(*online);
    keyword: Keyword_Result;
    free_result(*keyword);
    segment: Speech_Segment;
    free_segment(*segment);
    segments: [] Speech_Segment;
    free_segments(*segments);
} @test

// These used to crash (Tts, the manager, the extractor), hang (Vad) or give an empty answer as if all was well.
zero_values_are_errors :: (t: *Test) {
    samples := float32.[0, 0.5];
    isnt_open :: (error: string, caller := #scope_caller) #expand {
        caller.expect(contains(error, "isn't open"), error);
    }

    _, e1 := transcribe(Offline_Recognizer.{}, samples, 16000);
    isnt_open(e1);
    _, e2 := create_stream(Offline_Recognizer.{});
    isnt_open(e2);
    offline: Offline_Stream;
    isnt_open(accept_waveform(*offline, samples, 16000));
    isnt_open(decode(Offline_Recognizer.{}, offline));
    _, e3 := stream_result(offline);
    isnt_open(e3);

    _, e4 := create_stream(Online_Recognizer.{});
    isnt_open(e4);
    isnt_open(accept_waveform(Online_Stream.{}, samples, 16000));
    isnt_open(accept_silence(Online_Stream.{}, 16000));
    isnt_open(input_finished(Online_Stream.{}, 16000));
    isnt_open(decode(Online_Recognizer.{}, Online_Stream.{}));
    isnt_open(decode_ready(Online_Recognizer.{}, Online_Stream.{}));
    _, e5 := stream_result(Online_Recognizer.{}, Online_Stream.{});
    isnt_open(e5);
    nothing: int;
    _, e6 := transcribe_streaming(Online_Recognizer.{}, samples, 16000, *nothing, (n: *int, text: string, is_final: bool) {});
    isnt_open(e6);

    _, e7 := create_stream(Keyword_Spotter.{});
    isnt_open(e7);
    isnt_open(decode(Keyword_Spotter.{}, Online_Stream.{}));
    _, e8 := stream_result(Keyword_Spotter.{}, Online_Stream.{});
    isnt_open(e8);
    _, e9 := spot_keywords(Keyword_Spotter.{}, samples, 16000, *nothing, (n: *int, found: Keyword_Result) {});
    isnt_open(e9);

    isnt_open(accept_waveform(Vad.{}, samples));
    _, e10 := find_speech(Vad.{}, samples);
    isnt_open(e10);

    _, e11 := generate(Tts.{}, "hello");
    isnt_open(e11);
    _, e12 := compute_embedding(Speaker_Embedding_Extractor.{}, samples, 16000);
    isnt_open(e12);

    isnt_open(add_speaker(Speaker_Manager.{}, "a", samples));
    _, e13 := search_speaker(Speaker_Manager.{}, samples);
    isnt_open(e13);
    _, e14 := best_speakers(Speaker_Manager.{}, samples);
    isnt_open(e14);
    _, e15 := verify_speaker(Speaker_Manager.{}, "a", samples);
    isnt_open(e15);
    _, e16 := resample(Sherpa_Resampler.{}, samples);
    isnt_open(e16);
} @test

// Procedures with nowhere to put an error assert. Each is counted, and each must then return rather than reach C.
assertions_seen: int;

zero_values_assert_where_there_is_no_error_to_return :: (t: *Test) {
    new_context := context;
    new_context.assertion_failed = (loc: Source_Code_Location, message: string) -> bool {
        assertions_seen += 1;
        return false;
    };
    push_context new_context {
        assertions_seen = 0;
        r: Online_Recognizer;
        s: Online_Stream;
        k: Keyword_Spotter;
        v: Vad;
        tts: Tts;
        x: Speaker_Embedding_Extractor;
        m: Speaker_Manager;
        q: Sherpa_Resampler;

        expected := 0;
        check :: (result: $T, wanted: T, caller := #scope_caller) #expand {
            caller.expected += 1;
            expect_equal(result, wanted);
            expect_equal(assertions_seen, caller.expected);
        }
        check(is_ready(r, s), false);
        check(is_endpoint(r, s), false);
        check(is_ready(k, s), false);
        check(is_speech(v), false);
        check(sample_rate(tts), 0);
        check(num_speakers(tts), 0);
        check(dimension(x), 0);
        check(remove_speaker(m, "a"), false);
        check(has_speaker(m, "a"), false);
        check(num_speakers(m), 0);
        check(all_speakers(m).count, 0);
        _, found := next_segment(v);
        check(found, false);

        reset(r, s);
        reset(k, s);
        reset(v);
        flush(v);
        reset(q);
        expect_equal(assertions_seen, expected + 5);
    }
} @test

// ---- Errors say why ----

no_error_points_at_stderr :: (t: *Test) {
    // temp_dir(t)'s name is in temporary storage that the test runner has already reset (Jacket 0.44.0), so the next
    // temporary allocation would overwrite it: copy it out first, as faust's and git2's tests do.
    dir := copy_string(temp_dir(t));
    defer free(dir);
    junk := "this is not an ONNX model";
    path := tprint("%/silero_vad.onnx", dir);
    write_entire_file(path, junk);
    a, error := open_vad(vad_config_from_file(path));
    defer close(*a);
    expect(error != "");
    expect(!contains(error, "stderr"), error);
    expect(contains(error, "open_vad"), error);
} @test

missing_files_are_named :: (t: *Test) {
    // First, before anything else uses temporary storage: Extensions/Testing makes this string in temporary storage and
    // then resets it, so the test's first temporary allocation lands on top. Copying it there keeps it.
    dir := copy_temporary_string(temp_dir(t));

    offline: Offline_Recognizer_Config;
    offline.model_config.transducer.encoder = "/no/such/encoder.onnx";
    a, error := open_recognizer(offline);
    defer close(*a);
    expect(contains(error, "model_config.transducer.encoder"), error);
    expect(contains(error, "/no/such/encoder.onnx"), error);

    // The first that's missing, not just the first there is.
    encoder := tprint("%/encoder.onnx", dir);
    write_entire_file(encoder, "");
    offline.model_config.transducer.encoder = encoder;
    offline.model_config.transducer.decoder = "/no/such/decoder.onnx";
    b:, error = open_recognizer(offline);
    defer close(*b);
    expect(contains(error, "/no/such/decoder.onnx"), error);

    online: Online_Recognizer_Config;
    online.model_config.tokens = "/no/such/tokens.txt";
    c:, error = open_recognizer(online);
    defer close(*c);
    expect(contains(error, "model_config.tokens"), error);

    spotting: Keyword_Spotter_Config;
    spotting.keywords_file = "/no/such/keywords.txt";
    d:, error = open_keyword_spotter(spotting);
    defer close(*d);
    expect(contains(error, "keywords_file"), error);

    e:, error = open_vad(vad_config_from_file("/no/such/silero_vad.onnx"));
    defer close(*e);
    expect(contains(error, "silero_vad.model"), error);

    voice: Tts_Config;
    voice.model.vits.model = "/no/such/voice.onnx";
    f:, error = open_tts(voice);
    defer close(*f);
    expect(contains(error, "model.vits.model"), error);

    g:, error = open_speaker_embedding_extractor(.{ model = "/no/such/speaker.onnx" });
    defer close(*g);
    expect(contains(error, "/no/such/speaker.onnx"), error);

    missing, wave_error := read_wave("/no/such/speech.wav");
    defer close(*missing);
    expect(contains(wave_error, "no such file") && contains(wave_error, "/no/such/speech.wav"), wave_error);
    missing_channels:, wave_error = read_wave_channels("/no/such/speech.wav");
    defer close(*missing_channels);
    expect(contains(wave_error, "no such file"), wave_error);

    // A file that's there but isn't a WAV is a different problem.
    notes := tprint("%/notes.wav", dir);
    write_entire_file(notes, "not audio");
    bad:, wave_error = read_wave(notes);
    defer close(*bad);
    expect(contains(wave_error, "isn't a WAV"), wave_error);
} @test

empty_configs_say_so :: (t: *Test) {
    a, error := open_recognizer(Offline_Recognizer_Config.{});
    defer close(*a);
    expect(contains(error, "names no model files"), error);
    b:, error = open_recognizer(Online_Recognizer_Config.{});
    defer close(*b);
    expect(contains(error, "names no model files"), error);
    c:, error = open_keyword_spotter(.{});
    defer close(*c);
    expect(contains(error, "names no model files"), error);
    d:, error = open_vad(.{});
    defer close(*d);
    expect(contains(error, "names no model files"), error);
    e:, error = open_tts(.{});
    defer close(*e);
    expect(contains(error, "names no model files"), error);
    f:, error = open_speaker_embedding_extractor(.{});
    defer close(*f);
    expect(contains(error, "names no model files"), error);
} @test

// sherpa-onnx calls exit() on each of these, taking the program with it.
vad_configs_are_checked_first :: (t: *Test) {
    path := tprint("%/silero_vad.onnx", temp_dir(t));
    write_entire_file(path, "");

    rate := vad_config_from_file(path);
    rate.sample_rate = 44100;
    a, error := open_vad(rate);
    defer close(*a);
    expect(contains(error, "16000"), error);

    window := vad_config_from_file(path);
    window.silero_vad.window_size = -1;
    b:, error = open_vad(window);
    defer close(*b);
    expect(contains(error, "window_size"), error);

    c:, error = open_vad(vad_config_from_file(path), buffer_seconds = 0);
    defer close(*c);
    expect(contains(error, "buffer_seconds"), error);
} @test

vad_model_kind_comes_from_the_right_word :: (t: *Test) {
    expect_equal(vad_config_from_file("x/ten-vad.onnx").ten_vad.model, "x/ten-vad.onnx");
    expect_equal(vad_config_from_file("x/silero_vad.onnx").silero_vad.model, "x/silero_vad.onnx");
    // "ten" is in "attention", and that used to pick TEN.
    expect_equal(vad_config_from_file("x/silero_attention.onnx").silero_vad.model, "x/silero_attention.onnx");
} @test

// These all used to write a file, or an array, with a nonsense header and say nothing.
bad_sample_rates_are_errors :: (t: *Test) {
    samples := float32.[0, 0.5];
    path := tprint("%/out.wav", temp_dir(t));
    for rate: int.[0, -5, 999, 1_000_001, 100_000_000_000] {
        error := write_wave(path, samples, rate);
        expect(contains(error, "sample rate"), error);
        bytes, memory_error := write_wave_to_memory(samples, rate);
        expect(contains(memory_error, "sample rate"), memory_error);
        expect_equal(bytes.count, 0);
        _, open_error := open_resampler(rate, 16000);
        expect(contains(open_error, "sample rate"), open_error);
        _, open_error = open_resampler(16000, rate);
        expect(contains(open_error, "sample rate"), open_error);
    }
    channels: [1][] float32;
    channels[0] = samples;
    error := write_wave_channels(path, channels, 0);
    expect(contains(error, "sample rate"), error);
    none: [][] float32;
    error = write_wave_channels(path, none, 16000);
    expect(contains(error, "no channels"), error);
} @test

speaker_failures_say_why :: (t: *Test) {
    for dimension: int.[0, -3] {
        m, error := open_speaker_manager(dimension);
        defer close(*m);
        expect(contains(error, "dimension"), error);
        expect(m.handle == null);
    }

    m, error := open_speaker_manager(4);
    defer close(*m);
    require(error == "");
    alice := float32.[1, 0, 0, 0];
    short := float32.[1, 0];

    wrong := add_speaker(m, "wrong-size", short);
    expect(contains(wrong, "2 values") && contains(wrong, "4"), wrong);
    expect_equal(add_speaker(m, "alice", alice), "");
    taken := add_speaker(m, "alice", alice);
    expect(contains(taken, "already taken") && contains(taken, "alice"), taken);

    none: [][] float32;
    nothing := add_speaker(m, "nobody", none);
    expect(contains(nothing, "no embeddings"), nothing);
    mixed: [2][] float32;
    mixed[0] = alice;
    mixed[1] = short;
    wrong = add_speaker(m, "mixed", mixed);
    expect(contains(wrong, "2 values"), wrong);

    // These returned "", an empty list and false, the same as finding nobody.
    name, search_error := search_speaker(m, short);
    expect_equal(name, "");
    expect(contains(search_error, "2 values"), search_error);
    matches, best_error := best_speakers(m, short);
    expect_equal(matches.count, 0);
    expect(contains(best_error, "2 values"), best_error);
    same, verify_error := verify_speaker(m, "alice", short);
    expect(!same);
    expect(contains(verify_error, "2 values"), verify_error);

    same, verify_error = verify_speaker(m, "carol", alice);
    expect(!same);
    expect(contains(verify_error, "carol"), verify_error);

    // Finding nobody isn't an error.
    stranger := float32.[0, 0, 1, 0];
    name, search_error = search_speaker(m, stranger);
    expect_equal(name, "");
    expect_equal(search_error, "");
    same, verify_error = verify_speaker(m, "alice", stranger);
    expect(!same);
    expect_equal(verify_error, "");

    for count: int.[0, -1] {
        matches, best_error = best_speakers(m, alice, 0.1, count);
        expect_equal(matches.count, 0);
        expect_equal(best_error != "", count < 0);
    }

    expect(!remove_speaker(m, "carol"));
} @test

// ---- Plain integers ----

ints_pass_straight_through :: (t: *Test) {
    rate := 16000;
    channels := 1;
    threads := 3;
    samples := float32.[0, 0.5];

    bytes := write_wave_to_memory(samples, rate,, temp);
    wave, error := read_wave_from_memory(bytes);
    defer close(*wave);
    require(error == "");
    expect_equal(wave.sample_rate, rate);
    doubled := wave.sample_rate * 2 + channels;
    expect_equal(doubled, 32001);

    r, resampler_error := open_resampler(rate, rate / 2);
    defer close(*r);
    expect_equal(resampler_error, "");

    config: Offline_Recognizer_Config;
    config.model_config.num_threads = threads;
    config.feat_config.sample_rate = rate;
    c := to_c(config);
    expect_equal(c.model_config.num_threads, 3);
    expect_equal(c.feat_config.sample_rate, 16000);
} @test

// ---- Doc comments' promises, for what a fence can't reach ----

printing_a_config_reads_well :: (t: *Test) {
    text := tprint("%", vad_config_from_file("x/silero_vad.onnx"));
    expect(contains(text, "x/silero_vad.onnx"), text);
    expect(contains(text, "16000"), text);
} @test
