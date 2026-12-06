// What works without a model: versions, languages, errors, zero values.
#import "Basic";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "ggml";
#import "whisper";

reports_its_version :: (t: *Test) {
    expect_equal(whisper_version(), "1.9.6");
    expect_equal(ggml_version(), "1.0.0");
} @test

knows_its_languages :: (t: *Test) {
    expect_equal(whisper_language_id("en"), 0);
    expect_equal(whisper_language_code(0), "en");
    expect_equal(whisper_language_name(0), "english");
    de := whisper_language_id("de");
    expect(de > 0);
    expect_equal(whisper_language_code(de), "de");
    expect_equal(whisper_language_name(de), "german");
    expect_equal(whisper_language_id("german"), de);   // whisper.cpp takes full names too
    expect_equal(whisper_language_id("xx"), -1);
    expect_equal(whisper_language_code(-1), "");
    expect_equal(whisper_language_code(whisper_language_count()), "");
    expect(whisper_language_count() >= 99, tprint("% languages", whisper_language_count()));
} @test

fails_clearly_without_a_model :: (t: *Test) {
    dir := copy_string(temp_dir(t));   // before any other temporary allocation, which would overwrite it
    defer free(dir);
    set_ggml_log_level(.NONE);
    w, error := open_whisper("no/such/model.bin");
    defer close(*w);
    expect_equal(error.kind, Whisper_Error_Kind.NOT_FOUND);
    expect_equal(error_text(error), "NOT_FOUND: no file no/such/model.bin");

    path := tprint("%/not-a-model.bin", dir);
    require(write_entire_file(path, "This is not a whisper model, though it is long enough to be read as a header."), path);
    _, bad := open_whisper(path);
    expect_equal(bad.kind, Whisper_Error_Kind.INVALID_MODEL, error_text(bad));
    expect(contains(bad.message, "not-a-model.bin"));

    _, empty := open_whisper(cast([] u8) "");
    expect_equal(empty.kind, Whisper_Error_Kind.INVALID_MODEL);
    expect_equal(error_text(.{}), "no error");
} @test

zero_values_fail_or_do_nothing :: (t: *Test) {
    zero: Whisper;
    close(*zero);
    close(*zero);
    samples: [16000] float32;
    transcript, error := transcribe(*zero, samples);
    expect_equal(error.kind, Whisper_Error_Kind.INVALID_INPUT);
    free_transcript(*transcript);
    free_transcript(*transcript);
    tokens, token_error := tokenize(zero, "hello");
    expect(tokens.count == 0 && token_error != "");
    expect_equal(token_text(zero, 1), "");
    expect_equal(end_of_text_token(zero), -1);
} @test
