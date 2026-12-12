// Transcription with a real model, compared with upstream's own whisper-cli (see golden.jai). Each test skips itself,
// saying so, if the model or recording is missing. Get them with
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model
// Set WHISPER_MODELS to use a folder other than models/.
// Serial: each test here starts ggml's worker threads, which spin while they wait. Running several at once on a small machine
// oversubscribes it: on the 4-thread Windows runners this took tests from seconds to past the 120-second limit.
#import "Basic";
#import "String";
#import "Math";
#import "File";
#import "File_Utilities";
#import "Wav_File";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "ggml";
#import "whisper";

model_path :: (name: string) -> string {
    root := environment_variable("WHISPER_MODELS");
    if !root root = tprint("%../models", #filepath);
    return tprint("%/%", root, name);
}

// The model and the recording, or a skip saying how to get them.
Fixture :: struct {
    whisper: Whisper;
    samples: [] float32;
}

open_fixture :: (t: *Test) -> Fixture #expand {
    model := model_path("ggml-tiny.en.bin");
    wav := model_path("jfk.wav");
    if !file_exists(model) || !file_exists(wav) skip(t, tprint("no model or recording in %; fetch them with tools/fetch_model.jai", path_strip_filename(model)));
    set_ggml_log_level(.ERROR);
    f: Fixture;
    error: Whisper_Error;
    f.whisper, error = open_whisper(model);
    require(error.kind == .NONE, error_text(error));
    f.samples = read_jfk(wav);
    require(f.samples.count == 176000, tprint("% samples", f.samples.count));
    return f;
}

// jfk.wav is 16-bit PCM, 16 kHz mono; whisper-cli scales it by 1/32768 as this does.
read_jfk :: (path: string) -> [] float32 {
    bytes, ok := read_entire_file(path,, temp);
    if !ok return .[];
    format, data, valid := get_wav_header(bytes);
    if !valid || format.wBitsPerSample != 16 || format.nChannels != 1 || format.nSamplesPerSec != 16000 return .[];
    n := data.count / 2;
    samples := NewArray(n, float32,, temp);
    pcm := cast(*s16) data.data;
    for 0..n - 1 samples[it] = cast(float32) pcm[it] / 32768.0;
    return samples;
}

expect_segments :: (got: [] Whisper_Segment, want: [] Golden_Segment, loc := #caller_location) {
    expect(got.count == want.count, tprint("% segments, expected %", got.count, want.count), loc = loc);
    for 0..min(got.count, want.count) - 1 {
        g := got[it];
        w := want[it];
        expect_equal(g.text, w.text, tprint("segment % text", it), loc = loc);
        expect(g.start_ms == w.start_ms && g.end_ms == w.end_ms, tprint("segment % is % to % ms, expected % to %", it, g.start_ms, g.end_ms, w.start_ms, w.end_ms), loc = loc);
    }
}

greedy_matches_whisper_cli :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    expect(!f.whisper.multilingual);
    expect_equal(f.whisper.model_type, "tiny");
    expect_equal(f.whisper.vocabulary_size, 51864);

    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 4});
    defer free_transcript(*transcript);
    require(error.kind == .NONE, error_text(error));
    expect_equal(transcript.language, "en");
    expect_segments(transcript.segments, GREEDY);
} @test @serial

greedy_tokens_match_whisper_cli :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 4, token_timestamps = true});
    defer free_transcript(*transcript);
    require(error.kind == .NONE, error_text(error));
    expect_segments(transcript.segments, GREEDY);
    require(transcript.segments.count == 2);
    for segment, s: transcript.segments {
        want: [] Golden_Token = GREEDY_TOKENS_0;
        if s == 1 want = GREEDY_TOKENS_1;
        // whisper-cli's JSON leaves out the [_SOT_]-style tokens before the text: compare what it lists, in order.
        got: [..] Whisper_Token;
        got.allocator = temp;
        for segment.tokens if it.id < end_of_text_token(f.whisper) || it.id >= first_timestamp_token(f.whisper) array_add(*got, it);
        expect(got.count == want.count, tprint("segment %: % tokens, expected %", s, got.count, want.count));
        for i: 0..min(got.count, want.count) - 1 {
            g := got[i];
            w := want[i];
            expect(g.id == w.id && g.text == w.text, tprint("segment % token %: % \"%\", expected % \"%\"", s, i, g.id, g.text, w.id, w.text));
            // The JSON prints probabilities to six digits; other CPU variants may differ in the last ones.
            if !assert_that(abs(g.probability - w.p), less_than(0.002)) print("segment % token % \"%\": p %, expected %\n", s, i, g.text, g.probability, w.p);
            expect(g.start_ms == w.start_ms && g.end_ms == w.end_ms, tprint("segment % token % \"%\": % to % ms, expected % to %", s, i, g.text, g.start_ms, g.end_ms, w.start_ms, w.end_ms));
            expect_equal(token_text(f.whisper, g.id), g.text);
        }
    }
} @test @serial

beam_search_matches_whisper_cli :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    transcript, error := transcribe(*f.whisper, f.samples, .{strategy = .BEAM_SEARCH, beam_size = 5, threads = 4});
    defer free_transcript(*transcript);
    require(error.kind == .NONE, error_text(error));
    expect_segments(transcript.segments, BEAM);
} @test @serial

word_segments_match_whisper_cli :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 4, token_timestamps = true, max_segment_length = 1, split_on_word = true});
    defer free_transcript(*transcript);
    require(error.kind == .NONE, error_text(error));
    expect_segments(transcript.segments, WORDS);
} @test @serial

untimed_matches_whisper_cli :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 4, timestamps = false},, temp);
    require(error.kind == .NONE, error_text(error));
    builder: String_Builder;
    for transcript.segments append(*builder, it.text);
    expect_equal(builder_to_string(*builder,, temp), UNTIMED);
} @test @serial

tokenizer_agrees_with_the_model :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    // The ids whisper-cli's transcript has for these words.
    tokens, error := tokenize(f.whisper, " And so my fellow Americans",, temp);
    require(error == "");
    expect(tokens.count == 5 && tokens[0] == 843 && tokens[1] == 523 && tokens[2] == 616 && tokens[3] == 5891 && tokens[4] == 3399, tprint("tokens %", tokens));
    // And back.
    builder: String_Builder;
    for tokens append(*builder, token_text(f.whisper, it));
    expect_equal(builder_to_string(*builder,, temp), " And so my fellow Americans");
    expect_equal(token_text(f.whisper, -1), "");
    expect_equal(token_text(f.whisper, 1 << 20), "");
} @test @serial

Progress :: struct {
    percents: [..] int;
    segments: [..] string;
    asked: int;
}

calls_back_as_it_goes :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    progress: Progress;
    progress.percents.allocator = temp;
    progress.segments.allocator = temp;
    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 4}, *progress,
        on_progress = (p: *Progress, percent: int) { array_add(*p.percents, percent); },
        on_segment = (p: *Progress, segment: Whisper_Segment) { array_add(*p.segments, copy_string(segment.text,, temp)); },
        should_abort = (p: *Progress) -> bool { Atomics :: #import "Atomics"; Atomics.atomic_add(*p.asked, 1); return false; });
    defer free_transcript(*transcript);
    require(error.kind == .NONE, error_text(error));
    expect_segments(transcript.segments, GREEDY);
    expect(progress.segments.count == 2 && progress.segments[0] == GREEDY[0].text && progress.segments[1] == GREEDY[1].text, tprint("segments %", progress.segments));
    expect(progress.percents.count > 0, "no progress");
    for 1..progress.percents.count - 1 expect(progress.percents[it] >= progress.percents[it - 1]);
    expect(progress.asked > 0, "should_abort never asked");
} @test @serial

stops_when_asked :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    asked := 0;
    transcript, error := transcribe(*f.whisper, f.samples, .{threads = 2}, *asked,
        should_abort = (n: *int) -> bool { return true; });
    defer free_transcript(*transcript);
    expect_equal(error.kind, Whisper_Error_Kind.ABORTED);
    expect(transcript.segments.count == 0);
    // And the model still works after.
    again:, error = transcribe(*f.whisper, f.samples, .{threads = 4},, temp);
    expect(error.kind == .NONE);
    expect_segments(again.segments, GREEDY);
} @test @serial

transcribes_from_two_threads_at_once :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    Thread :: #import "Thread";
    Job :: struct { whisper: *Whisper; samples: [] float32; text: string; ok: bool; }
    jobs: [2] Job;
    threads: [2] Thread.Thread;
    run_job :: (thread: *Thread.Thread) -> s64 {
        job := cast(*Job) thread.data;
        transcript, error := transcribe(job.whisper, job.samples, .{threads = 2},, temp);
        job.ok = error.kind == .NONE && transcript.segments.count == 2;
        // Copied: the transcript is in this thread's temporary storage, which goes when the thread does.
        if job.ok job.text = copy_string(transcript.segments[1].text);
        return 0;
    }
    for *jobs {
        it.whisper = *f.whisper;
        it.samples = f.samples;
        Thread.thread_init(*threads[it_index], run_job);
        threads[it_index].data = it;
        Thread.thread_start(*threads[it_index]);
    }
    for *threads { Thread.thread_is_done(it, -1); Thread.thread_deinit(it); }
    for jobs {
        defer free(it.text);
        expect(it.ok, tprint("thread % failed", it_index));
        expect_equal(it.text, GREEDY[1].text);
    }
} @test @serial

opens_from_memory :: (t: *Test) {
    model := model_path("ggml-tiny.en.bin");
    if !file_exists(model) skip(t, "no model; fetch it with tools/fetch_model.jai");
    bytes, ok := read_entire_file(model);
    require(ok);
    // Bytes without the model's magic number aren't one. (whisper.cpp takes even a bare header for an empty model.)
    short, short_error := open_whisper(cast([] u8) slice(bytes, 4, 1024));
    defer close(*short);
    expect_equal(short_error.kind, Whisper_Error_Kind.INVALID_MODEL);
    expect(short.handle == null);
    whisper, error := open_whisper(cast([] u8) bytes);
    free(bytes);
    defer close(*whisper);
    require(error.kind == .NONE, error_text(error));
    expect_equal(whisper.model_type, "tiny");
} @test @serial

refuses_bad_input :: (t: *Test) {
    f := open_fixture(t);
    defer close(*f.whisper);
    _, empty := transcribe(*f.whisper, .[]);
    expect_equal(empty.kind, Whisper_Error_Kind.INVALID_INPUT);
    _, unknown := transcribe(*f.whisper, f.samples, .{language = "xx"});
    expect_equal(unknown.kind, Whisper_Error_Kind.INVALID_INPUT);
    expect(contains(unknown.message, "xx"));
    _, german := transcribe(*f.whisper, f.samples, .{language = "de"});
    expect_equal(german.kind, Whisper_Error_Kind.INVALID_INPUT);
    _, translate := transcribe(*f.whisper, f.samples, .{translate = true});
    expect_equal(translate.kind, Whisper_Error_Kind.INVALID_INPUT);
} @test @serial
