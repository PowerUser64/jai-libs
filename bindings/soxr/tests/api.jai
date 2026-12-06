// The wrapper's own promises: errors, the zero value, a second close, and the raw API.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "soxr";
C :: #import "soxr/c";

version :: (t: *Test) {
    expect_equal(soxr_version(), "0.1.3");
    expect_equal(soxr_version(), C.SOXR_THIS_VERSION_STR);
    expect_equal(to_string(C.soxr_version()), "libsoxr-0.1.3");
} @test

enums_match_the_header :: (t: *Test) {
    expect_equal(cast(int) Soxr_Quality.QUICK, C.SOXR_QQ);
    expect_equal(cast(int) Soxr_Quality.LOW, C.SOXR_LQ);
    expect_equal(cast(int) Soxr_Quality.MEDIUM, C.SOXR_MQ);
    expect_equal(cast(int) Soxr_Quality.BITS_16, C.SOXR_16_BITQ);
    expect_equal(cast(int) Soxr_Quality.HIGH, C.SOXR_HQ);
    expect_equal(cast(int) Soxr_Quality.BITS_24, C.SOXR_24_BITQ);
    expect_equal(cast(int) Soxr_Quality.VERY_HIGH, C.SOXR_VHQ);
    expect_equal(cast(int) Soxr_Quality.BITS_32, C.SOXR_32_BITQ);
    expect_equal(cast(int) Soxr_Data_Type.FLOAT32, cast(int) C.soxr_datatype_t.FLOAT32_I);
    expect_equal(cast(int) Soxr_Data_Type.FLOAT64, cast(int) C.soxr_datatype_t.FLOAT64_I);
    expect_equal(cast(int) Soxr_Data_Type.INT32, cast(int) C.soxr_datatype_t.INT32_I);
    expect_equal(cast(int) Soxr_Data_Type.INT16, cast(int) C.soxr_datatype_t.INT16_I);
} @test

// The structs soxr returns by value come back as the header documents them, which also checks `unsigned long`.
raw_specs_round_trip :: (t: *Test) {
    q := C.soxr_quality_spec_(C.SOXR_HQ, C.SOXR_VR);
    expect_equal(q.precision, 20.0);
    expect_equal(q.phase_response, 50.0);
    expect_equal(q.flags & C.SOXR_VR, cast(C.C_Ulong) C.SOXR_VR);
    expect(q.e == null);
    very_high := C.soxr_quality_spec_(C.SOXR_VHQ, 0);
    expect_equal(very_high.precision, 28.0);
    io := C.soxr_io_spec_(.INT16_I, .FLOAT64_I);
    expect_equal(io.itype, C.soxr_datatype_t.INT16_I);
    expect_equal(io.otype, C.soxr_datatype_t.FLOAT64_I);
    expect_equal(io.scale, 1.0);
    runtime := C.soxr_runtime_spec_(3);
    expect_equal(runtime.num_threads, 3);
    expect_equal(runtime.log2_min_dft_size, 10);
    expect_equal(runtime.log2_large_dft_size, 17);
    expect_equal(runtime.coef_size_kbytes, 400);
} @test

raw_api_takes_the_wrappers_handle :: (t: *Test) {
    r := open_resampler(44100, 48000);
    defer close(*r);
    expect_equal(to_string(C.soxr_engine(r.handle)), engine(r));
    expect(C.soxr_error(r.handle) == null);
} @test

bad_arguments_are_errors :: (t: *Test) {
    expect_error :: (error: string, wanted: string, loc := #caller_location) {
        expect(begins_with(error, wanted), tprint("gave \"%\", wanted \"%...\"", error, wanted), loc = loc);
    }
    for rate: float64.[0, -44100, FLOAT64_NAN, FLOAT64_INFINITY, -FLOAT64_INFINITY] {
        r, error := open_resampler(rate, 48000);
        expect_error(error, "soxr.open_resampler: the input rate must be positive and finite");
        expect(r.handle == null);
        close(*r);
        r, error = open_resampler(48000, rate);
        expect_error(error, "soxr.open_resampler: the output rate must be positive and finite");
        close(*r);
        out:, error = resample(float32.[0, 0], rate, 48000);
        expect_error(error, "soxr.resample: the input rate must be positive and finite");
        expect_equal(out.count, 0);
    }
    for channels: int.[0, -1, 65537] {
        r, error := open_resampler(44100, 48000, channels);
        expect_error(error, "soxr.open_resampler: channels must be from 1 to 65536");
        close(*r);
        _, error = resample(float32.[0, 0], 44100, 48000, channels);
        expect_error(error, "soxr.resample: channels must be from 1 to 65536");
    }
    _, odd := resample(float32.[0, 0, 0], 44100, 48000, channels = 2);
    expect_equal(odd, "soxr.resample: 3 samples don't divide into 2 channels");

    r, error := open_resampler(44100, 48000, options = .{ gain = -1 });
    expect_error(error, "soxr.open_resampler: gain must be finite and at least 0");
    close(*r);
    r, error = open_resampler(44100, 48000, options = .{ quality = cast(Soxr_Quality) 9 });
    expect_error(error, "soxr.open_resampler: unknown quality 9");
    close(*r);

} @test

mismatched_buffers_are_errors :: (t: *Test) {
    r, error := open_resampler(44100, 48000, channels = 2);
    defer close(*r);
    expect_equal(error, "");
    floats: [8] float32;
    shorts: [8] s16;
    out: [64] float32;
    _, _, e1 := process(*r, shorts, out);
    expect_equal(e1, "soxr.process: the resampler takes float32, not s16");
    _, _, e2 := process(*r, floats, shorts);
    expect_equal(e2, "soxr.process: the resampler gives float32, not s16");
    _, _, e3 := process(*r, array_view(floats, 0, 3), out);
    expect_equal(e3, "soxr.process: 3 samples don't divide into 2 channels");
    _, _, e4 := process(*r, floats, array_view(out, 0, 5));
    expect_equal(e4, "soxr.process: an output of 5 samples doesn't divide into 2 channels");
    appended: [..] float64;
    expect_equal(process(*r, floats, *appended), "soxr.process: the resampler gives float32, not float64");
    expect_equal(flush(*r, *appended), "soxr.flush: the resampler gives float32, not float64");
    expect_equal(appended.count, 0);

    // An empty input is not the end of the stream.
    written, used, e5 := process(*r, array_view(floats, 0, 0), out);
    expect_equal(e5, "");
    expect_equal(used, 0);
    expect_equal(written.count, 0);
    _, used, e5 = process(*r, floats, out);
    expect_equal(e5, "");
    expect_equal(used, 8);
} @test

the_zero_value_fails_clearly :: (t: *Test) {
    r: Soxr_Resampler;
    floats: [4] float32;
    out: [..] float32;
    _, _, error := process(*r, floats, floats);
    expect_equal(error, "soxr.process: this Soxr_Resampler isn't open; get one from open_resampler");
    expect_equal(process(*r, floats, *out), "soxr.process: this Soxr_Resampler isn't open; get one from open_resampler");
    _, error = flush(*r, floats);
    expect_equal(error, "soxr.flush: this Soxr_Resampler isn't open; get one from open_resampler");
    expect_equal(flush(*r, *out), "soxr.flush: this Soxr_Resampler isn't open; get one from open_resampler");
    expect_equal(reset(*r), "soxr.reset: this Soxr_Resampler isn't open; get one from open_resampler");
    expect_equal(set_io_ratio(*r, 1), "soxr.set_io_ratio: this Soxr_Resampler isn't open; get one from open_variable_resampler");
    expect_equal(delay(r), 0.0);
    expect_equal(clips(r), 0);
    expect_equal(engine(r), "");
    expect_equal(out.count, 0);
    close(*r);
    close(*r);
} @test

close_twice_is_safe :: (t: *Test) {
    r, error := open_resampler(48000, 44100);
    expect_equal(error, "");
    expect(r.handle != null);
    close(*r);
    expect(r.handle == null);
    close(*r);
    floats: [4] float32;
    _, _, after := process(*r, floats, floats);
    expect_equal(after, "soxr.process: this Soxr_Resampler isn't open; get one from open_resampler");

    v := open_variable_resampler(4);
    close(*v);
    close(*v);
    expect(v.handle == null);
} @test

prints_readably :: (t: *Test) {
    r := open_resampler(44100, 48000, 2);
    defer close(*r);
    text := tprint("%", r);
    expect(contains(text, "channels = 2") && contains(text, "FLOAT32"), text);
    expect_equal(tprint("%", Soxr_Quality.VERY_HIGH), "VERY_HIGH");
} @test
