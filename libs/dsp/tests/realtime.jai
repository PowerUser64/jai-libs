// The real-time contract, checked: every process path, run with an allocator that counts and a look at temporary
// storage. Set up beforehand, as a plugin would, anything allocating or using temporary storage here is a failure.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

PATH_RATE :: 48000.0;

path_counted := 0;
path_counting_allocator :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    if mode == .ALLOCATE || mode == .RESIZE || mode == .FREE path_counted += 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, data);
}

Path_Result :: struct { name: string; allocations: int; temporary: int; }

process_paths_touch_no_memory :: (t: *Test) {
    x: [256] float;
    y: [256] float;
    long_x: [5000] float;
    long_y: [5000] float;
    x64: [256] float64;
    y64: [256] float64;
    noise: White_Noise;
    init(*noise);
    process(*noise, x);
    process(*noise, long_x);

    biquad: Biquad;
    init(*biquad, design_rbj(.PEAKING, 1000, PATH_RATE, 1, 3));
    sos: Sos_Filter;
    init(*sos, design_butterworth(4, 1000, PATH_RATE));
    svf: Svf;
    init(*svf, .PEAKING, 1000, PATH_RATE, 1, 3);
    pole: One_Pole;
    init(*pole, .LOWPASS, 1000, PATH_RATE);
    blocker: Dc_Blocker;
    fir: Fir_Filter;
    init(*fir, float64.[1, 2, 3, 4, 5]);
    defer close(*fir);
    smoother: Smoother;
    init(*smoother, 10, PATH_RATE, .LINEAR);
    follower: Envelope_Follower;
    init(*follower, PATH_RATE, 1, 50, .RMS, rms_window_ms = 10);
    line: Delay_Line;
    init(*line, 2000);
    defer close(*line);
    osc: Poly_Blep_Oscillator;
    init(*osc, PATH_RATE, 440, .SAW);
    pink: Pink_Noise;
    init(*pink, 1);
    dither: Tpdf_Dither;
    init(*dither, 1);
    pcm: [256] s16;

    ir: [1000] float;
    ir[0] = 1;
    late: Partitioned_Convolver(float);
    init(*late, ir, 64);
    defer close(*late);
    zero_small: Partitioned_Convolver(float);
    init(*zero_small, ir, 64, zero_latency = true);
    defer close(*zero_small);
    zero_large: Partitioned_Convolver(float);
    init(*zero_large, ir, 1024, zero_latency = true);
    defer close(*zero_large);
    zero_odd: Partitioned_Convolver(float); // Bluestein's algorithm, in the FFT
    init(*zero_odd, ir, 89, zero_latency = true);
    defer close(*zero_odd);

    frames: Stft(float);
    init(*frames, .{ n_fft = 256, hop = 64 });
    defer close(*frames);
    bins: [129] Complex32;
    stream: Stft_Stream;
    init(*stream, .{ n_fft = 256, hop = 64 });
    defer close(*stream);
    stream_odd: Stft_Stream;
    init(*stream_odd, .{ n_fft = 1000, hop = 300 });
    defer close(*stream_odd);
    plan := make_real_fft_plan(float, 256);
    defer close(*plan);
    complex_plan := make_fft_plan(float, 256);
    defer close(*complex_plan);
    complex_in: [256] Complex32;
    complex_out: [256] Complex32;
    bank := make_mel_filterbank(float, PATH_RATE, 256, 40);
    defer close(*bank);
    magnitudes: [129] float;
    mels: [40] float;

    oversamplers: [5] Oversampler;
    factors := int.[1, 2, 4, 8, 16];
    for factors init(*oversamplers[it_index], it, 256);
    defer for *oversamplers close(it);
    oversampler64: Oversampler(float64);
    init(*oversampler64, 8, 256);
    defer close(*oversampler64);

    results: [64] Path_Result;
    result_count := 0;

    path :: (name: string, code: Code) #expand {
        allocations_before := path_counted;
        temporary_before := context.temporary_storage.total_bytes_occupied;
        #insert code;
        results[result_count] = .{ name, path_counted - allocations_before, cast(int) (context.temporary_storage.total_bytes_occupied - temporary_before) };
        result_count += 1;
    }

    saved := context.allocator;
    context.allocator = .{ path_counting_allocator, null };

    path("Biquad", #code { set_coefficients(*biquad, design_rbj(.PEAKING, 2000, PATH_RATE, 1, 3)); process(*biquad, x, y); });
    path("Biquad ramp", #code { process_ramped(*biquad, x, y, design_rbj(.PEAKING, 3000, PATH_RATE, 1, 3)); });
    path("Sos_Filter", #code { set_coefficients(*sos, design_butterworth(4, 2000, PATH_RATE)); process(*sos, x, y); });
    path("Sos_Filter ramp", #code { process_ramped(*sos, x, y, design_butterworth(4, 3000, PATH_RATE)); });
    path("Sos_Filter ramp, new length", #code { process_ramped(*sos, x, y, design_butterworth(6, 3000, PATH_RATE)); });
    path("Chebyshev I", #code { process_ramped(*sos, x, y, design_chebyshev1(6, 1, 2000, PATH_RATE)); });
    path("Chebyshev II", #code { process_ramped(*sos, x, y, design_chebyshev2(6, 40, 2000, PATH_RATE)); });
    path("Bessel", #code { process_ramped(*sos, x, y, design_bessel(6, 2000, PATH_RATE)); });
    path("bandpass", #code { process_ramped(*sos, x, y, design_butterworth(4, 2000, PATH_RATE, .BANDPASS, 3000)); });
    path("response_at", #code { g, p := response_at(design_butterworth(4, 2000, PATH_RATE), 100, PATH_RATE); });
    // Automation can take a design past Nyquist: failing mustn't cost anything either.
    path("failed Butterworth", #code { process_ramped(*sos, x, y, design_butterworth(4, PATH_RATE, PATH_RATE)); });
    path("failed Chebyshev I", #code { process_ramped(*sos, x, y, design_chebyshev1(4, 1, PATH_RATE, PATH_RATE)); });
    path("failed Chebyshev II", #code { process_ramped(*sos, x, y, design_chebyshev2(4, 40, PATH_RATE, PATH_RATE)); });
    path("failed Bessel", #code { process_ramped(*sos, x, y, design_bessel(4, PATH_RATE, PATH_RATE)); });
    path("failed order", #code { process_ramped(*sos, x, y, design_butterworth(0, 100, PATH_RATE)); });
    path("failed rate", #code { process_ramped(*sos, x, y, design_chebyshev1(4, 1, 100, 0)); });
    path("failed kind", #code { process_ramped(*sos, x, y, design_chebyshev2(4, 40, 100, PATH_RATE, .PEAKING)); });
    path("failed upper", #code { process_ramped(*sos, x, y, design_bessel(4, 100, PATH_RATE, .BANDPASS, 50)); });
    path("failed RBJ", #code { process_ramped(*biquad, x, y, design_rbj(.LOWPASS, PATH_RATE, PATH_RATE)); });
    path("Svf", #code { set_cutoff(*svf, 2000); process(*svf, x, y); });
    path("Svf setters", #code { set_q(*svf, 2); set_gain_db(*svf, 4); set_parameters(*svf, 200, 3, 1); process(*svf, x, y); });
    path("Svf ramp", #code { process_ramped(*svf, x, y, 2000, 2, 3); });
    path("One_Pole", #code { set_cutoff(*pole, 2000); process(*pole, x, y); });
    path("Dc_Blocker", #code { process(*blocker, x, y); });
    path("Fir_Filter", #code { process(*fir, x, y); reset(*fir); });
    path("Smoother", #code { set_target(*smoother, 1); apply(*smoother, y); process(*smoother, y); });
    path("Envelope_Follower", #code { process(*follower, x, y); set_times(*follower, PATH_RATE, 2, 20); reset(*follower, 0.5); });
    path("Delay_Line", #code { for x { write(*line, it); y[it_index] = read_cubic(*line, 100.5) + read_linear(*line, 3.5) + read_allpass(*line, 7.5); } });
    path("oscillator", #code { process(*osc, y); });
    path("noise", #code { process(*noise, y); process(*pink, y); });
    path("decibels", #code { a := db_to_amplitude(-6.0); d := amplitude_to_db(a); });
    path("dither and formats", #code { float_to_int16_dithered(x, pcm, *dither); float_to_int16(x, pcm); int16_to_float(pcm, y); });
    path("Partitioned_Convolver", #code { process(*late, x, y); });
    path("zero latency, 64 in 256", #code { process(*zero_small, x, y); });
    path("zero latency, 1024 in 256", #code { process(*zero_large, x, y); });
    path("zero latency, Bluestein", #code { process(*zero_odd, x, y); reset(*zero_odd); });
    path("Stft frames", #code { transform_frame(*frames, x, bins); inverse_frame(*frames, bins, y); });
    path("Stft_Stream process", #code { process(*stream, long_x, long_y, #code { stream.bins[1] = .{}; }); reset(*stream); });
    path("Stft_Stream analyze", #code { analyze(*stream, long_x, #code { stream.bins[1] = .{}; }); });
    path("Stft_Stream, 1000 and 300", #code { process(*stream_odd, long_x, long_y, #code {}); });
    path("real FFT", #code { fft_forward(*plan, x, bins); fft_inverse(*plan, bins, y); });
    path("complex FFT", #code { fft_forward(*complex_plan, complex_in, complex_out); fft_inverse(*complex_plan, complex_out, complex_in); });
    path("analytic signal", #code { analytic_signal(*complex_plan, x, complex_out); });
    path("mel", #code { apply_mel_filterbank(*bank, magnitudes, mels); });
    path("Oversampler 1", #code { downsample(*oversamplers[0], upsample(*oversamplers[0], x), y); reset(*oversamplers[0]); });
    path("Oversampler 2", #code { downsample(*oversamplers[1], upsample(*oversamplers[1], x), y); reset(*oversamplers[1]); });
    path("Oversampler 4", #code { downsample(*oversamplers[2], upsample(*oversamplers[2], x), y); });
    path("Oversampler 8", #code { downsample(*oversamplers[3], upsample(*oversamplers[3], x), y); });
    path("Oversampler 16", #code { downsample(*oversamplers[4], upsample(*oversamplers[4], x), y); });
    path("Oversampler float64", #code { downsample(*oversampler64, upsample(*oversampler64, x64), y64); });

    context.allocator = saved;

    expect(result_count > 40);
    for array_view(results, 0, result_count) {
        expect(it.allocations == 0, tprint("%: % allocator calls", it.name, it.allocations));
        expect(it.temporary == 0, tprint("%: % bytes of temporary storage", it.name, it.temporary));
    }
} @test

// The counting itself works, or a pass above would mean nothing.
the_counting_can_fail :: (t: *Test) {
    saved := context.allocator;
    context.allocator = .{ path_counting_allocator, null };
    before := path_counted;
    a := NewArray(16, float);
    array_free(a);
    context.allocator = saved;
    expect(path_counted - before >= 2, "the allocator path_counted nothing");

    temporary_before := context.temporary_storage.total_bytes_occupied;
    tprint("%", 12345);
    expect(context.temporary_storage.total_bytes_occupied > temporary_before, "temporary storage path_counted nothing");
} @test

// The failed designs' messages are what they always were, though made at compile time now.
failed_designs_say_why :: (t: *Test) {
    _, e1 := design_butterworth(4, PATH_RATE, PATH_RATE);
    expect_equal(e1, "dsp.design_butterworth: cutoff must lie between 0 and rate / 2");
    _, e2 := design_chebyshev1(0, 1, 100, PATH_RATE);
    expect_equal(e2, "dsp.design_chebyshev1: order must be from 1 to 16");
    _, e3 := design_bessel(2, 100, 0);
    expect_equal(e3, "dsp.design_bessel: rate must be positive");
    _, e4 := design_chebyshev2(2, 40, 100, PATH_RATE, .PEAKING);
    expect_equal(e4, "dsp.design_chebyshev2: kind must be LOWPASS, HIGHPASS, BANDPASS or BANDSTOP");
    _, e5 := design_butterworth(2, 100, PATH_RATE, .BANDPASS, 50);
    expect_equal(e5, "dsp.design_butterworth: upper must lie between cutoff and rate / 2");
    sos, e6 := design_butterworth(2, 100, PATH_RATE);
    expect_equal(e6, "");
    expect_equal(sos.count, 1);
} @test
