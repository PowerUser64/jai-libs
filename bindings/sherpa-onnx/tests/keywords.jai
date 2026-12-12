// The tests of keyword spotting that need its model. Like those in models.jai, they skip themselves without it, and fail with
// JAI_LIBS_REQUIRE_TEST_MODELS set.
//
// They have a file of their own, and the model a cache entry of its own in CI, so that both can be taken out alone. The model
// is Apache-2.0, and was trained on GigaSpeech, whose terms allow non-commercial use: see tools/fetch_model.jai.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sherpa-onnx";

keywords_are_spotted_in_the_right_clips :: (t: *Test) {
    folder := model_path(KWS_DIR);
    need_model(t, folder);
    clips := clips_path();
    need_model(t, clips);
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

keyword_results_free_under_any_allocator :: (t: *Test) {
    folder := model_path(KWS_DIR);
    need_model(t, folder);
    clips := clips_path();
    need_model(t, clips);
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

// The keywords are those of test_wavs/test_keywords.txt in upstream's archive of the model, and the times its program's.
keywords_and_their_times_match_upstream :: (t: *Test) {
    folder := model_path(KWS_DIR);
    need_model(t, folder);
    clips := clips_path();
    need_model(t, clips);
    config := keyword_config_from_folder(folder);
    expect(ends_with(config.keywords_file, "keywords.txt")); // Upstream's example keywords. None of them is said here.
    spotter, error := open_keyword_spotter(config);
    defer close(*spotter);
    require(error == "");

    Hit :: struct {
        name: string;
        times: [] float32;
        start: float32;
    }
    spot :: (spotter: Keyword_Spotter, path: string, keywords: string) -> [] Hit {
        hits: [..] Hit;
        hits.allocator = temp;
        wave := read_wave(path);
        defer close(*wave);
        stream := create_stream(spotter, keywords);
        defer close(*stream);
        accept_waveform(stream, wave.samples, wave.sample_rate);
        input_finished(stream, wave.sample_rate);
        while is_ready(spotter, stream) {
            decode(spotter, stream);
            found := stream_result(spotter, stream,, temp);
            if found.keyword {
                array_add(*hits, .{ found.keyword, found.timestamps, found.start_time });
                reset(spotter, stream);
            }
        }
        return hits;
    }
    KEYWORDS :: "▁ L IGHT ▁UP @LIGHT_UP/▁LOVE LY ▁CHI L D @LOVELY_CHILD/▁FOR E VER @FOREVER";
    first := spot(spotter, tprint("%/test_wavs/0.wav", clips), KEYWORDS);
    require(first.count == 1);
    expect_equal(first[0].name, "LIGHT_UP");
    expect_times(first[0].times, float32.[3.04, 3.08, 3.12, 3.16], 0.09);
    expect(within(first[0].start, 0, 0.0001)); // Upstream's program prints 0 too.

    second := spot(spotter, tprint("%/test_wavs/1.wav", clips), KEYWORDS);
    require(second.count == 2);
    expect_equal(second[0].name, "LOVELY_CHILD");
    expect_times(second[0].times, float32.[5.44, 5.56, 5.84, 6.00, 6.04], 0.09);
    expect_equal(second[1].name, "FOREVER");
    expect_times(second[1].times, float32.[4.48, 4.64, 4.68], 0.09); // Counted from the reset after the first.

    // A stream without them finds none of the folder's own keywords.
    Nothing :: struct {}
    nothing: Nothing;
    wave := read_wave(tprint("%/test_wavs/1.wav", clips));
    defer close(*wave);
    count, spot_error := spot_keywords(spotter, wave.samples, wave.sample_rate, *nothing, (n: *Nothing, found: Keyword_Result) {});
    expect_equal(spot_error, "");
    expect_equal(count, 0);

    // And with them, given to the one call that does it all.
    names: [..] string;
    names.allocator = temp;
    count, spot_error = spot_keywords(spotter, wave.samples, wave.sample_rate, *names, (names: *[..] string, found: Keyword_Result) {
        array_add(names, copy_string(found.keyword,, temp));
    }, keywords = KEYWORDS);
    expect_equal(spot_error, "");
    require(count == 2 && names.count == 2);
    expect_equal(names[0], "LOVELY_CHILD");
    expect_equal(names[1], "FOREVER");
} @test
