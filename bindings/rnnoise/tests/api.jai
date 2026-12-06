// Handles, errors and models.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "rnnoise";

close_is_safe_twice_and_on_zero_values :: (t: *Test) {
    d, error := open_rnnoise();
    expect_equal(error, "");
    expect(d.handle != null);
    close(*d);
    expect(d.handle == null);
    close(*d);
    zero: Rnnoise_Denoiser;
    close(*zero);

    m: Rnnoise_Model;
    close(*m);
    close(*m);
} @test

constants :: (t: *Test) {
    expect_equal(RNNOISE_FRAME_SIZE, 480);
    expect_equal(RNNOISE_SAMPLE_RATE, 48000);
    expect_equal(RNNOISE_FRAME_DELAY, 960);
    expect_equal(RNNOISE_STREAM_LATENCY, 1440);
    C :: #import "rnnoise/c";
    expect_equal(C.rnnoise_get_frame_size(), RNNOISE_FRAME_SIZE);
    expect(array_find(string.["avx2", "sse4.1", "sse2", "neon"], rnnoise_simd()));
    #if CPU == .ARM64 expect_equal(rnnoise_simd(), "neon");
    else expect(rnnoise_simd() != "neon");
    // Printing a zero value works, and a denoiser's print carries its counters.
    expect(tprint("%", Rnnoise_Model.{}).count > 0);
    d := Rnnoise_Denoiser.{ frames = 12345 };
    expect(contains(tprint("%", d), "12345"));
} @test

bad_models_fail_with_a_reason :: (t: *Test) {
    m, error := make_rnnoise_model(.[]);
    expect(contains(error, "too short"), error);
    close(*m);

    junk: [256] u8;
    for *junk it.* = cast(u8) it_index;
    m, error = make_rnnoise_model(junk);
    expect(contains(error, "DNNw"), error);
    close(*m);

    // A real blob, cut short: the header of its first array is fine, but what it describes isn't all there.
    blob := rnnoise_default_model_blob();
    defer array_free(blob);
    m, error = make_rnnoise_model(array_view(blob, 0, blob.count / 2));
    expect(contains(error, "every array"), error);
    expect(m.handle == null);
    close(*m);

    // Only the first array's header: parsed, but none of the network's arrays are there.
    m, error = make_rnnoise_model(array_view(blob, 0, 64));
    expect(error != "", "a blob of one header loaded");
    close(*m);

    m, error = load_rnnoise_model("no/such/model.bin");
    expect(contains(error, "can't read no/such/model.bin"), error);
    close(*m);

    closed: Rnnoise_Model;
    d, open_error := open_rnnoise(*closed);
    expect(contains(open_error, "isn't loaded"), open_error);
    close(*d);
} @test

a_loaded_model_gives_the_built_in_models_output :: (t: *Test) {
    blob := rnnoise_default_model_blob();
    defer array_free(blob);
    model, error := make_rnnoise_model(blob);
    defer close(*model);
    require_equal(error, "");

    input := to_float32(add_noise(speech_like(SR,, temp), 5, 6,, temp),, temp);
    built_in := rnnoise(input,, temp);
    loaded, loaded_error := rnnoise(input, *model,, temp);
    require_equal(loaded_error, "");
    same := true;
    for built_in if it != loaded[it_index] same = false;
    expect(same, "the built-in model as a blob gives different output");

    // The same blob through a file.
    path := tprint("%/rnnoise-model-test.bin", temp_folder());
    require(write_entire_file(path, blob.data, blob.count));
    from_file, file_error := load_rnnoise_model(path);
    defer close(*from_file);
    expect_equal(file_error, "");
    file_delete(path);

    // Change the weights, and the output changes: the model really is the blob's. Halve every float in the first array
    // (conv1's), which keeps the blob valid.
    changed := array_copy(blob,, temp);
    first_size := (cast(*s32) (changed.data + 12)).*;
    weights: [] float32;
    weights.data = cast(*float32) (changed.data + 64);
    weights.count = first_size / 4;
    for *weights it.* *= 0.5;
    other, other_error := make_rnnoise_model(changed);
    defer close(*other);
    require_equal(other_error, "");
    different := rnnoise(input, *other,, temp);
    differs := false;
    for built_in if it != different[it_index] differs = true;
    expect(differs, "changing the model's weights changed nothing");
} @test

temp_folder :: () -> string {
    #if OS == .WINDOWS {
        folder := environment_variable("TEMP");
        return ifx folder then folder else ".";
    } else {
        return tprint("%..", #filepath);
    }
}
