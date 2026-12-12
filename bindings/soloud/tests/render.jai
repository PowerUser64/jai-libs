// Everything here renders through the null driver with `mix`: no audio device, no network, no media files. Input is
// generated here, and expected values come from the math (constant-power panning, the sine's own RMS, a filter's
// response), not from earlier runs.
#import "Basic";
#import "Math";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "testkit";
#import "soloud";

RATE :: 44100;
BLOCK :: 2048;

// A hard clipper with no post-scaler: what goes in is what comes out, so levels can be checked exactly.
exact_engine :: (channels := 2, sample_rate := RATE) -> Soloud {
    engine: Soloud;
    err := init(*engine, .NULL_DRIVER, cast(Soloud_Flags) 0, sample_rate, BLOCK, channels);
    assert(err.kind == .NONE, err.message);
    set_post_clip_scaler(engine, 1);
    return engine;
}

CENTER: float64 : 0.70710678; // cos(45 degrees): each side's gain at pan 0

sine :: (frequency: float64, amplitude: float64, seconds: float64, rate: int = RATE) -> [] float32 {
    samples := NewArray(cast(int) (seconds * cast(float64) rate), float32);
    for *samples it.* = cast(float32) (amplitude * sin(TAU64 * frequency * cast(float64) it_index / cast(float64) rate));
    return samples;
}

// A view of one interleaved channel's RMS, over frames first..last-1.
rms :: (samples: [] float32, channels: int, channel: int, first := 0, last := -1) -> float64 {
    end := ifx last < 0 then samples.count / channels else last;
    sum: float64;
    for i: first..end - 1 {
        v := cast(float64) samples[i * channels + channel];
        sum += v * v;
    }
    return sqrt(sum / cast(float64) (end - first));
}

peak :: (samples: [] float32) -> float64 {
    p: float64;
    for samples p = max_or_nan(p, abs(cast(float64) it));
    return p;
}

// Frequency from upward zero crossings, over one channel.
frequency_of :: (samples: [] float32, channels: int, channel: int, rate: int = RATE) -> float64 {
    frames := samples.count / channels;
    first_cross, last_cross := -1, -1;
    crossings := 0;
    for i: 1..frames - 1 {
        a, b := samples[(i - 1) * channels + channel], samples[i * channels + channel];
        if a < 0 && b >= 0 {
            if first_cross < 0 first_cross = i;
            last_cross = i;
            crossings += 1;
        }
    }
    if crossings < 2 return 0;
    return cast(float64) (crossings - 1) * cast(float64) rate / cast(float64) (last_cross - first_cross);
}

// The largest difference between the rendered channel and the input, allowing the one sample of latency the linear
// resampler has. `gain` is what the channel should have applied.
worst_difference :: (out: [] float32, input: [] float32, gain: float64) -> float64 {
    worst: float64;
    frames := min(out.count / 2 - 1, input.count);
    for i: 0..frames - 1 worst = max_or_nan(worst, abs(cast(float64) out[(i + 1) * 2] - gain * cast(float64) input[i]));
    return worst;
}

near :: (actual: float64, expected: float64, tolerance: float64) -> bool {
    ok := false;
    if abs(actual - expected) <= tolerance ok = true;  // not `ok := ...`, which a NaN passes on the official compiler
    if !ok print("  expected % +- %, got %\n", expected, tolerance, actual);
    return ok;
}

// Both are false for NaN. Each comparison is a whole condition, as the official compiler takes a NaN for true elsewhere.
above :: (actual: float64, limit: float64) -> bool {
    if actual > limit return true;
    return false;
}

between :: (actual: float64, low: float64, high: float64) -> bool {
    if actual >= low if actual <= high return true;
    return false;
}

// A canonical PCM WAV file, written by hand so the decoder has something it didn't make.
wav_bytes :: (samples: [] s16, channels: u16, rate: u32) -> [] u8 {
    data_size := cast(u32) (samples.count * 2);
    out := NewArray(44 + cast(int) data_size, u8);
    put :: (out: [] u8, at: int, bytes: *void, n: int) {
        memcpy(out.data + at, bytes, n);
    }
    u32_at :: (out: [] u8, at: int, v: u32) {
        x := v;
        put(out, at, *x, 4);
    }
    u16_at :: (out: [] u8, at: int, v: u16) {
        x := v;
        put(out, at, *x, 2);
    }
    put(out, 0, "RIFF".data, 4);
    u32_at(out, 4, 36 + data_size);
    put(out, 8, "WAVEfmt ".data, 8);
    u32_at(out, 16, 16);
    u16_at(out, 20, 1);
    u16_at(out, 22, channels);
    u32_at(out, 24, rate);
    u32_at(out, 28, rate * channels * 2);
    u16_at(out, 32, channels * 2);
    u16_at(out, 34, 16);
    put(out, 36, "data".data, 4);
    u32_at(out, 40, data_size);
    memcpy(out.data + 44, samples.data, data_size);
    return out;
}

// ---- Levels and timing -----------------------------------------------------------------------------------------------

sine_keeps_its_amplitude_and_frequency :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(440, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    play(engine, wav, volume = 1);
    out := render(engine, 0.9);
    defer array_free(out);

    expected_peak := 0.5 * CENTER;
    expect(near(peak(out), expected_peak, 0.002));
    expect(near(rms(out, 2, 0), expected_peak / sqrt(2.0), 0.002));
    expect(near(rms(out, 2, 1), expected_peak / sqrt(2.0), 0.002));
    expect(near(frequency_of(out, 2, 0), 440, 0.5));

    // Sample by sample: at equal rates the resampler must not change anything.
    expect(near(worst_difference(out, samples, CENTER), 0, 0.0001));
} @test

volume_scales_linearly :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.8, 0.5);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    for volume: float32.[1, 0.5, 0.125] {
        voice := play(engine, wav, volume = volume);
        out := render(engine, 0.25);
        defer array_free(out);
        expect(near(rms(out, 2, 0), cast(float64) volume * 0.8 * CENTER / sqrt(2.0), 0.002));
        expect(near(get_volume(voice), volume, 0.0001));
        stop(voice);
    }

    // The source's own volume is the default for its voices, and global volume multiplies.
    set_volume(wav, 0.5);
    set_global_volume(engine, 0.5);
    expect(near(get_global_volume(engine), 0.5, 0.0001));
    play(engine, wav);
    out := render(engine, 0.25);
    defer array_free(out);
    expect(near(rms(out, 2, 0), 0.25 * 0.8 * CENTER / sqrt(2.0), 0.002));
} @test

pan_follows_constant_power :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    full := 0.5 / sqrt(2.0);

    // Hard left and hard right silence the other side.
    voice := play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.2);
    expect(near(rms(out, 2, 0), full, 0.002));
    expect(near(rms(out, 2, 1), 0, 0.0001));
    array_free(out);

    // set_pan on the same voice. Skip the block in which the change ramps in.
    set_pan(voice, 1);
    expect(near(get_pan(voice), 1, 0.0001));
    out = render(engine, 0.2);
    expect(near(rms(out, 2, 0, BLOCK), 0, 0.0001));
    expect(near(rms(out, 2, 1, BLOCK), full, 0.002));
    array_free(out);

    // Partway: left gain cos((pan + 1) * pi / 4), right gain sin of the same.
    set_pan(voice, 0.5);
    out = render(engine, 0.2);
    expect(near(rms(out, 2, 0, BLOCK), full * cos(1.5 * PI64 / 4), 0.002));
    expect(near(rms(out, 2, 1, BLOCK), full * sin(1.5 * PI64 / 4), 0.002));
    array_free(out);

    set_pan_absolute(voice, 0.25, 1);
    out = render(engine, 0.2);
    expect(near(rms(out, 2, 0, BLOCK), full * 0.25, 0.002));
    expect(near(rms(out, 2, 1, BLOCK), full, 0.002));
    array_free(out);
} @test

roundoff_clipper_and_scaler_are_as_documented :: (t: *Test) {
    engine: Soloud;
    err := init(*engine, .NULL_DRIVER, sample_rate = RATE, buffer_size = BLOCK); // default flags: CLIP_ROUNDOFF
    expect(err.kind == .NONE);
    defer close(*engine);
    expect(near(get_post_clip_scaler(engine), 0.95, 0.0001));

    // A constant level through hard-left panning, so its gain is 1. SoLoud's curve is 0.87x - 0.1x^3 up to x = 1.65,
    // where it flattens out at 0.9862875; then comes the scaler.
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    for *samples it.* = 1;
    wav := wav_from_samples(samples);
    defer close(*wav);
    voice := play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.1);
    defer array_free(out);
    expect(near(out[BLOCK], (0.87 - 0.1) * 0.95, 0.0005));

    set_volume(voice, 3);
    loud := render(engine, 0.1);
    defer array_free(loud);
    expect(near(loud[loud.count - 2], 0.9862875 * 0.95, 0.0005));
} @test

relative_speed_changes_pitch_and_length :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(500, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    voice := play(engine, wav, volume = 1);
    expect(set_relative_play_speed(voice, 2).kind == .NONE);
    expect(near(get_relative_play_speed(voice), 2, 0.0001));
    out := render_until_finished(engine, 5);
    defer array_free(out);
    seconds := cast(float64) (out.count / 2) / RATE;
    // One second at double speed is half a second, rounded up to the end of a mix block.
    expect(near(seconds, 0.5, cast(float64) BLOCK / RATE + 0.02));
    expect(near(frequency_of(out, 2, 0), 1000, 5));
} @test

source_rate_is_resampled_to_the_engine_rate :: (t: *Test) {
    engine := exact_engine(sample_rate = 48000);
    defer close(*engine);
    expect(backend_sample_rate(engine) == 48000);
    samples := sine(300, 0.5, 1, rate = 22050);
    defer array_free(samples);
    wav := wav_from_samples(samples, sample_rate = 22050);
    defer close(*wav);
    expect(near(length(wav), 1, 0.001));

    play(engine, wav, volume = 1);
    out := render(engine, 0.5);
    defer array_free(out);
    expect(near(frequency_of(out, 2, 0, rate = 48000), 300, 1));
    expect(near(rms(out, 2, 0, BLOCK), 0.5 * CENTER / sqrt(2.0), 0.01));
} @test

mono_engine_and_multichannel_output :: (t: *Test) {
    samples := sine(1000, 0.5, 0.5);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    mono := exact_engine(channels = 1);
    defer close(*mono);
    expect(backend_channels(mono) == 1);
    play(mono, wav, volume = 1);
    out := render(mono, 0.25);
    defer array_free(out);
    expect(out.count == RATE / 4);
    assert_that(rms(out, 1, 0, BLOCK), greater_than(0.1));

    quad := exact_engine(channels = 4);
    defer close(*quad);
    play(quad, wav, volume = 1);
    out4 := render(quad, 0.25);
    defer array_free(out4);
    expect(out4.count == RATE);
    for 0..3 assert_that(rms(out4, 4, it, BLOCK), greater_than(0.05));
} @test

mix_handles_any_length_and_16_bit :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    play(engine, wav, volume = 1);

    // Far beyond the engine's scratch space, which would overflow if `mix` passed it through as one call.
    big := NewArray(RATE * 2, float32);
    defer array_free(big);
    expect(mix(engine, big) == RATE);
    expect(near(rms(big, 2, 0), 0.5 * CENTER / sqrt(2.0), 0.002));

    // An odd count leaves half a frame, which comes back zeroed.
    odd := NewArray(101, float32);
    defer array_free(odd);
    odd[100] = 9;
    expect(mix(engine, odd) == 50);
    expect(odd[100] == 0);

    // The same signal as s16: the float value times 32767.
    ints := NewArray(BLOCK, s16);
    defer array_free(ints);
    expect(mix(engine, ints) == BLOCK / 2);
    max_int: int;
    for ints max_int = max(max_int, abs(cast(int) it));
    expect(near(cast(float64) max_int, 32767 * 0.5 * CENTER, 40));
} @test

offline_mixing_leaves_denormals_alone :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    play(engine, wav);
    out := render(engine, 0.05);
    array_free(out);

    // SoLoud sets flush-to-zero in the mixing thread unless told not to. Here that thread is the caller's.
    tiny: float32 = 1.0e-30;
    tiny *= 1.0e-10;
    assert_that(abs(tiny), greater_than(0));
} @test

// ---- Voices -----------------------------------------------------------------------------------------------------------

stopping_a_voice_silences_it :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_looping(wav);

    voice := play(engine, wav, volume = 1);
    expect(is_valid(voice));
    expect(get_looping(voice));
    expect(voice_count(engine) == 1);
    before := render(engine, 0.3); // past the sound's end, to show the loop
    defer array_free(before);
    assert_that(rms(before, 2, 0, cast(int) (0.2 * RATE)), greater_than(0.1));
    expect(loop_count(voice) == 1);

    stop(voice);
    expect(!is_valid(voice));
    expect(voice_count(engine) == 0);
    after := render(engine, 0.1);
    defer array_free(after);
    expect(peak(after) == 0);

    // Ended voices can still be asked things.
    expect(get_volume(voice) == 0);
    set_volume(voice, 1);
} @test

stopping_the_source_stops_all_its_voices :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_looping(wav);
    a := play(engine, wav);
    b := play(engine, wav);
    expect(count_voices(engine, wav) == 2);
    stop(wav);
    expect(!is_valid(a) && !is_valid(b));
    expect(count_voices(engine, wav) == 0);

    c := play(engine, wav);
    stop_all(engine);
    expect(!is_valid(c));
} @test

a_sound_ends_by_itself :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.25);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    voice := play(engine, wav);
    out := render_until_finished(engine, 10);
    defer array_free(out);
    expect(!is_valid(voice));
    expect(near(cast(float64) (out.count / 2) / RATE, 0.25, cast(float64) BLOCK / RATE + 0.02));
} @test

pause_holds_the_position :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    voice := play(engine, wav, volume = 1, paused = true);
    expect(get_pause(voice));
    quiet := render(engine, 0.1);
    defer array_free(quiet);
    expect(peak(quiet) == 0);
    expect(near(stream_position(voice), 0, 0.0001));

    set_pause(voice, false);
    loud := render(engine, 0.1);
    defer array_free(loud);
    assert_that(rms(loud, 2, 0, BLOCK), greater_than(0.2));
    expect(near(stream_position(voice), 0.1, 0.002));

    expect(seek(voice, 0.5).kind == .NONE);
    expect(near(stream_position(voice), 0.5, 0.002));
} @test

faders_reach_their_targets :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    full := 0.5 * CENTER / sqrt(2.0);

    voice := play(engine, wav, volume = 1);
    fade_volume(voice, 0, 0.5);
    out := render(engine, 0.5);
    defer array_free(out);
    // A linear fade: the second quarter of the fade averages 5/8 of full level, near enough 0.62 of the RMS.
    quarter := RATE / 4;
    early := rms(out, 2, 0, 0, quarter);
    late := rms(out, 2, 0, quarter);
    assert_that(early, greater_than(0.6 * full));
    assert_that(late, less_than(0.5 * full));
    assert_that(get_volume(voice), less_than(0.1));
    tail := render(engine, 0.1);
    defer array_free(tail);
    expect(near(rms(tail, 2, 0, BLOCK), 0, 0.002));

    schedule_stop(voice, 0.05);
    gone := render(engine, 0.2);
    array_free(gone);
    expect(!is_valid(voice));

    // Pan fader, and speed fader, as a change in what the getters report.
    other := play(engine, wav, volume = 1);
    fade_pan(other, -1, 0.1);
    fade_relative_play_speed(other, 2, 0.1);
    done := render(engine, 0.3);
    array_free(done);
    expect(near(get_pan(other), -1, 0.001));
    expect(near(get_relative_play_speed(other), 2, 0.001));

    set_global_volume(engine, 1);
    fade_global_volume(engine, 0, 0.1);
    done = render(engine, 0.3);
    array_free(done);
    expect(near(get_global_volume(engine), 0, 0.001));
} @test

voice_groups_act_on_all_members :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.25, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    group := make_voice_group(engine);
    expect(group.handle != 0);
    expect(is_empty(group));
    a := play(engine, wav, volume = 1);
    b := play(engine, wav, volume = 1);
    expect(add(group, a).kind == .NONE);
    expect(add(group, b).kind == .NONE);
    expect(!is_empty(group));
    set_volume(group, 0.5);
    expect(near(get_volume(a), 0.5, 0.0001));
    expect(near(get_volume(b), 0.5, 0.0001));

    // Two equal voices at half volume add to one at full volume.
    out := render(engine, 0.1);
    defer array_free(out);
    expect(near(rms(out, 2, 0, BLOCK), 0.25 * CENTER / sqrt(2.0), 0.002));

    stop(group);
    expect(!is_valid(a) && !is_valid(b));

    owner, handle := group.engine, group.handle;
    expect(C.Soloud_isVoiceGroup(owner, handle) != 0);
    close(*group);
    expect(C.Soloud_isVoiceGroup(owner, handle) == 0);
    expect(group.engine == null && group.handle == 0);
} @test

// ---- Filters ----------------------------------------------------------------------------------------------------------

// Renders one tone through a filter. Returns its RMS, skipping the settling time.
filtered_level :: (filter: Soloud_Filter, frequency: float64) -> float64 {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(frequency, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_filter(wav, 0, filter);
    play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.5);
    defer array_free(out);
    return rms(out, 2, 0, RATE / 8);
}

lowpass_attenuates_highs_and_passes_lows :: (t: *Test) {
    filter, err := make_biquad_filter(.LOWPASS, 500, 1);
    expect(err.kind == .NONE);
    defer close(*filter);
    unfiltered := 0.5 / sqrt(2.0);
    // Two poles: about -12 dB per octave, so far above a -60 dB drop is expected for 500 Hz to 16 kHz (5 octaves).
    assert_that(filtered_level(filter, 16000), less_than(0.002 * unfiltered));
    expect(near(filtered_level(filter, 50), unfiltered, 0.05 * unfiltered));
} @test

highpass_is_the_opposite :: (t: *Test) {
    filter := make_biquad_filter(.HIGHPASS, 5000, 1);
    defer close(*filter);
    unfiltered := 0.5 / sqrt(2.0);
    assert_that(filtered_level(filter, 100), less_than(0.01 * unfiltered));
    expect(near(filtered_level(filter, 15000), unfiltered, 0.1 * unfiltered));
} @test

live_filter_parameters_apply :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(8000, 0.5, 2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    filter := make_biquad_filter(.LOWPASS, 200, 1);
    defer close(*filter);
    set_filter(wav, 0, filter);

    voice := play(engine, wav, volume = 1, pan = -1);
    low := render(engine, 0.3);
    defer array_free(low);
    assert_that(rms(low, 2, 0, BLOCK), less_than(0.01));

    // Wet 0 is dry signal, whatever the filter is set to. Each change takes one block to arrive.
    set_filter_parameter(voice, 0, Biquad_Param.WET, 0);
    expect(near(get_filter_parameter(voice, 0, Biquad_Param.WET), 0, 0.0001));
    dry := render(engine, 0.3);
    defer array_free(dry);
    expect(near(rms(dry, 2, 0, BLOCK), 0.5 / sqrt(2.0), 0.005));
} @test

global_filter_covers_the_whole_mix :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(16000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    filter := make_biquad_filter(.LOWPASS, 300, 1);
    defer close(*filter);
    set_global_filter(engine, 0, filter);
    play(engine, wav, volume = 1);
    out := render(engine, 0.5);
    defer array_free(out);
    assert_that(rms(out, 2, 0, RATE / 8), less_than(0.002));
    clear_global_filter(engine, 0);
} @test

echo_repeats_an_impulse :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    // One second of silence with a single loud sample at the start.
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    samples[100] = 1;
    wav := wav_from_samples(samples);
    defer close(*wav);
    filter, err := make_echo_filter(0.1, 0.5);
    expect(err.kind == .NONE);
    defer close(*filter);
    set_filter(wav, 0, filter);
    play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.45);
    defer array_free(out);

    // Peak in the window around each repeat, 0.1 seconds apart, halving each time.
    window_peak :: (out: [] float32, seconds: float64) -> float64 {
        center := cast(int) (seconds * RATE) + 100;
        p: float64;
        for i: max(center - 90, 0)..center + 90 p = max_or_nan(p, abs(cast(float64) out[i * 2]));
        return p;
    }
    expect(near(window_peak(out, 0), 1, 0.01));
    expect(near(window_peak(out, 0.1), 0.5, 0.01));
    expect(near(window_peak(out, 0.2), 0.25, 0.01));
    expect(near(window_peak(out, 0.3), 0.125, 0.01));
    // Between repeats, silence.
    assert_that(window_peak(out, 0.05), less_than(0.001));
} @test

lofi_quantizes :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(200, 0.5, 0.5);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    filter := make_lofi_filter(cast(float32) RATE, 2); // 2 bits: at most a handful of distinct levels
    defer close(*filter);
    set_filter(wav, 0, filter);
    play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.25);
    defer array_free(out);
    distinct: [..] float32;
    defer array_free(distinct);
    for i: 0..out.count / 2 - 1 array_add_if_unique(*distinct, out[i * 2]);
    expect(distinct.count >= 2 && distinct.count <= 8);
} @test

equalizer_cuts_a_band :: (t: *Test) {
    eq := make_eq_filter();
    defer close(*eq);
    for 1..8 expect(set_band(eq, it, 0).kind == .NONE);
    unfiltered := 0.5 / sqrt(2.0);
    assert_that(filtered_level(eq, 1000), less_than(0.05 * unfiltered));
    expect(set_band(eq, 0, 1).kind == .INVALID_PARAMETER);
    expect(set_band(eq, 9, 1).kind == .INVALID_PARAMETER);
    expect(set_band(eq, 1, 5).kind == .INVALID_PARAMETER);
} @test

dc_removal_removes_dc :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    for *samples it.* = 0.5;
    wav := wav_from_samples(samples);
    defer close(*wav);
    filter := make_dc_removal_filter(0.05);
    defer close(*filter);
    set_filter(wav, 0, filter);
    play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.8);
    defer array_free(out);
    assert_that(rms(out, 2, 0, RATE / 2), less_than(0.01));
} @test

every_filter_runs_and_reports_its_params :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    noise := make_soloud_noise();
    defer close(*noise);
    noise_voice := play(engine, noise);
    robot := make_robotize_filter();
    flanger := make_flanger_filter();
    freeverb := make_freeverb_filter();
    bass := make_bassboost_filter();
    shaper := make_waveshaper_filter(0.5);
    fft := make_fft_filter();
    duck := make_duck_filter(engine, noise_voice);
    defer {
        close(*robot);
        close(*flanger);
        close(*freeverb);
        close(*bass);
        close(*shaper);
        close(*fft);
        close(*duck);
    }

    filters := Soloud_Filter.[robot, flanger, freeverb, bass, shaper, fft, duck];
    for filter: filters {
        level := filtered_level(filter, 1000);
        assert_that(level, greater_than(0.001)); expect(level == level); // not silent, not NaN
        expect(filter_param_count(filter) >= 1);
        expect(filter_param_name(filter, 0) == "Wet");
        expect(filter_param_max(filter, 0) == 1);
        expect(filter_param_min(filter, 0) == 0);
    }
    expect(filter_param_count(freeverb) == 5);
    expect(filter_param_name(freeverb, 2) == "Room size");
    stop_all(engine);
} @test

// ---- Sources ----------------------------------------------------------------------------------------------------------

speech_sounds_like_a_voice_for_the_right_length :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    speech, err := make_soloud_speech("The quick brown fox jumps over the lazy dog.");
    expect(err.kind == .NONE);
    defer close(*speech);
    voice := play(engine, speech);
    out := render_until_finished(engine, 30);
    defer array_free(out);

    expect(!is_valid(voice));
    seconds := cast(float64) (out.count / 2) / 44100;
    assert_that(seconds, greater_than(1)); assert_that(seconds, less_than(8)); // nine words at a robot's pace
    assert_that(peak(out), greater_than(0.05));
    assert_that(peak(out), at_most(1));
    // Speech is voiced: its energy is mostly below the sample rate's upper half, and it isn't DC.
    assert_that(frequency_of(out, 2, 0), greater_than(50));

    // More text takes longer.
    short := make_soloud_speech("Hi.");
    defer close(*short);
    play(engine, short);
    brief := render_until_finished(engine, 30);
    defer array_free(brief);
    expect(brief.count < out.count / 3);
    assert_that(peak(brief), greater_than(0.02));

    // New text and a lower base pitch give a different result.
    expect(set_text(short, "Hi.").kind == .NONE);
    expect(set_params(short, base_frequency = 800, waveform = .SAW).kind == .NONE);
    play(engine, short);
    low := render_until_finished(engine, 30);
    defer array_free(low);
    assert_that(peak(low), greater_than(0.02));
    same := low.count == brief.count;
    if same {
        same = memcmp(low.data, brief.data, low.count * size_of(float32)) == 0;
    }
    expect(!same);
} @test

sfxr_presets_make_short_sounds_and_seeds_repeat :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);

    render_preset :: (engine: Soloud, preset: Sfxr_Preset, seed: int) -> [] float32 {
        sfxr, err := make_sfxr(preset, seed);
        assert(err.kind == .NONE);
        defer close(*sfxr);
        play(engine, sfxr);
        return render_until_finished(engine, 30);
    }

    for preset: Sfxr_Preset.[.COIN, .LASER, .EXPLOSION, .POWERUP, .HURT, .JUMP, .BLIP] {
        out := render_preset(engine, preset, 7);
        defer array_free(out);
        seconds := cast(float64) (out.count / 2) / 44100;
        assert_that(seconds, greater_than(0.01)); assert_that(seconds, less_than(15));
        assert_that(peak(out), greater_than(0.01));
        assert_that(peak(out), at_most(1));
    }

    a := render_preset(engine, .LASER, 5);
    b := render_preset(engine, .LASER, 5);
    c := render_preset(engine, .LASER, 6);
    defer {
        array_free(a);
        array_free(b);
        array_free(c);
    }
    expect(a.count == b.count && memcmp(a.data, b.data, a.count * size_of(float32)) == 0);
    expect(a.count != c.count || memcmp(a.data, c.data, a.count * size_of(float32)) != 0);
} @test

noise_is_random_with_no_dc_and_the_right_level :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    noise := make_soloud_noise(.WHITE);
    defer close(*noise);
    play(engine, noise, volume = 1);
    out := render(engine, 1);
    defer array_free(out);
    mean: float64;
    for i: 0..out.count / 2 - 1 mean += out[i * 2];
    mean /= cast(float64) (out.count / 2);
    assert_that(abs(mean), less_than(0.01));
    assert_that(rms(out, 2, 0), greater_than(0.01));
    set_type(noise, .PINK);
} @test

vic_makes_a_tone_at_its_register_frequency :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    vic := make_vic();
    defer close(*vic);
    set_model(vic, .NTSC);
    expect(get_model(vic) == .NTSC);
    set_register(vic, .ALTO, 200);
    expect(get_register(vic, .ALTO) == 200);
    play(engine, vic, volume = 1);
    out := render(engine, 0.25);
    defer array_free(out);
    assert_that(peak(out), greater_than(0.01));
    // NTSC clock 1022727 Hz. Alto divider: clock / 8 / (128 - (value & 127)) / 16... = (127 - 72) -> about 145 Hz; a
    // range keeps this about the register doing something, since the formula is upstream's approximation.
    frequency := frequency_of(out, 2, 0);
    assert_that(frequency, greater_than(50)); assert_that(frequency, less_than(2000));
    set_register(vic, .ALTO, 0);
    silent := render(engine, 0.25);
    defer array_free(silent);
    assert_that(rms(silent, 2, 0, RATE / 8), less_than(0.001));
} @test

vizsn_speaks :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    vizsn := make_vizsn("hyvää päivää");
    defer close(*vizsn);
    play(engine, vizsn);
    out := render_until_finished(engine, 30);
    defer array_free(out);
    assert_that(peak(out), greater_than(0.01));
    expect(out.count > 44100 / 10);
} @test

// ---- WAV decoding -----------------------------------------------------------------------------------------------------

wav_from_memory_decodes_exactly :: (t: *Test) {
    N := RATE / 2;
    pcm := NewArray(N, s16);
    defer array_free(pcm);
    for *pcm it.* = cast(s16) (12000 * sin(TAU64 * 300 * cast(float64) it_index / RATE));
    bytes := wav_bytes(pcm, 1, cast(u32) RATE);
    defer array_free(bytes);

    wav, err := load_wav(bytes);
    expect(err.kind == .NONE);
    defer close(*wav);
    expect(near(length(wav), 0.5, 0.0001));

    // The bytes needn't outlive the call, and SoLoud must not have taken ownership of them either.
    memset(bytes.data, 0, bytes.count);

    engine := exact_engine();
    defer close(*engine);
    voice := play(engine, wav, volume = 1, pan = -1);
    out := render(engine, 0.4);
    defer array_free(out);
    expected := NewArray(N, float32);
    defer array_free(expected);
    for pcm expected[it_index] = cast(float32) it / 32768;
    expect(near(worst_difference(out, expected, 1), 0, 0.0001));
    expect(near(rms(out, 2, 1), 0, 0.00001));
    stop(voice);
} @test

stereo_wav_keeps_its_channels_apart :: (t: *Test) {
    N := RATE / 2;
    pcm := NewArray(N * 2, s16);
    defer array_free(pcm);
    for i: 0..N - 1 {
        pcm[i * 2] = cast(s16) (16000 * sin(TAU64 * 400 * cast(float64) i / RATE));
        pcm[i * 2 + 1] = cast(s16) (8000 * sin(TAU64 * 1000 * cast(float64) i / RATE));
    }
    bytes := wav_bytes(pcm, 2, cast(u32) RATE);
    defer array_free(bytes);
    wav, err := load_wav(bytes);
    expect(err.kind == .NONE);
    defer close(*wav);

    engine := exact_engine();
    defer close(*engine);
    play(engine, wav, volume = 1);
    out := render(engine, 0.4);
    defer array_free(out);
    expect(near(frequency_of(out, 2, 0), 400, 1));
    expect(near(frequency_of(out, 2, 1), 1000, 1));
    ratio := rms(out, 2, 0) / rms(out, 2, 1);
    expect(near(ratio, 2, 0.02));
} @test

wav_stream_plays_from_a_private_copy :: (t: *Test) {
    N := RATE / 2;
    pcm := NewArray(N, s16);
    defer array_free(pcm);
    for *pcm it.* = cast(s16) (12000 * sin(TAU64 * 300 * cast(float64) it_index / RATE));
    bytes := wav_bytes(pcm, 1, cast(u32) RATE);
    defer array_free(bytes);

    stream, err := load_wav_stream(bytes);
    expect(err.kind == .NONE);
    defer close(*stream);
    expect(near(length(stream), 0.5, 0.0001));
    memset(bytes.data, 0, bytes.count);

    engine := exact_engine();
    defer close(*engine);
    play(engine, stream, volume = 1, pan = -1);
    out := render(engine, 0.25);
    defer array_free(out);
    expect(near(frequency_of(out, 2, 0), 300, 1));
    expect(near(rms(out, 2, 0, BLOCK), 12000.0 / 32768 / sqrt(2.0), 0.002));
} @test

wav_from_a_file_on_disk :: (t: *Test) {
    N := RATE / 4;
    pcm := NewArray(N, s16);
    defer array_free(pcm);
    for *pcm it.* = cast(s16) (12000 * sin(TAU64 * 300 * cast(float64) it_index / RATE));
    bytes := wav_bytes(pcm, 1, cast(u32) RATE);
    defer array_free(bytes);
    path := tprint("%soloud_test_tmp.wav", #filepath);
    expect(write_entire_file(path, bytes.data, bytes.count));
    defer file_delete(path);

    wav, err := load_wav(path);
    expect(err.kind == .NONE);
    defer close(*wav);
    expect(near(length(wav), 0.25, 0.0001));

    stream, stream_err := load_wav_stream(path);
    expect(stream_err.kind == .NONE);
    defer close(*stream);
    expect(near(length(stream), 0.25, 0.0001));
} @test

raw_integer_samples_convert :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);

    ints := NewArray(RATE / 2, s16);
    defer array_free(ints);
    for *ints it.* = cast(s16) (16384 * sin(TAU64 * 500 * cast(float64) it_index / RATE));
    wav16 := wav_from_samples(ints);
    defer close(*wav16);
    play(engine, wav16, volume = 1, pan = -1);
    out := render(engine, 0.25);
    defer array_free(out);
    expect(near(rms(out, 2, 0, BLOCK), 0.5 / sqrt(2.0), 0.002));
    stop_all(engine);

    bytes := NewArray(RATE / 2, u8);
    defer array_free(bytes);
    for *bytes it.* = cast(u8) (128 + 64 * sin(TAU64 * 500 * cast(float64) it_index / RATE));
    wav8 := wav_from_samples(bytes);
    defer close(*wav8);
    play(engine, wav8, volume = 1, pan = -1);
    out8 := render(engine, 0.25);
    defer array_free(out8);
    expect(near(rms(out8, 2, 0, BLOCK), 0.5 / sqrt(2.0), 0.01));
} @test

raw_two_channel_samples_are_not_interleaved :: (t: *Test) {
    N := RATE / 2;
    samples := NewArray(N * 2, float32);
    defer array_free(samples);
    for i: 0..N - 1 samples[i] = cast(float32) (0.5 * sin(TAU64 * 400 * cast(float64) i / RATE));
    wav := wav_from_samples(samples, channels = 2);
    defer close(*wav);
    expect(near(length(wav), 0.5, 0.001));
    engine := exact_engine();
    defer close(*engine);
    play(engine, wav, volume = 1);
    out := render(engine, 0.25);
    defer array_free(out);
    expect(near(frequency_of(out, 2, 0), 400, 1));
    assert_that(peak(out), greater_than(0.2));
    expect(near(rms(out, 2, 1), 0, 0.0001));
} @test

// ---- Bus, queue, 3D ---------------------------------------------------------------------------------------------------

bus_scales_and_filters_what_is_routed_to_it :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);

    bus, err := make_soloud_bus();
    expect(err.kind == .NONE);
    defer close(*bus);
    bus_voice := play(engine, bus, volume = 1);
    expect(is_valid(bus_voice));
    voice := play(bus, wav, volume = 1);
    expect(is_valid(voice));
    first := render(engine, 0.2);
    defer array_free(first);
    level := rms(first, 2, 0, BLOCK);
    // Through two center pans: one for the sound onto the bus, one for the bus onto the output.
    expect(near(level, 0.5 * 0.5 / sqrt(2.0), 0.002));
    expect(active_voice_count(bus) == 1);

    // The bus's volume scales everything on it.
    set_volume(bus_voice, 0.5);
    second := render(engine, 0.2);
    defer array_free(second);
    expect(near(rms(second, 2, 0, BLOCK), level * 0.5, level * 0.02));

    // Stopping the bus stops what's on it, and silence follows.
    stop(bus_voice);
    third := render(engine, 0.1);
    defer array_free(third);
    expect(peak(third) == 0);
} @test

annexed_voice_moves_to_the_bus :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    bus := make_soloud_bus();
    defer close(*bus);
    bus_voice := play(engine, bus, volume = 1);
    voice := play(engine, wav, volume = 1);
    out := render(engine, 0.05);
    array_free(out);
    annex(bus, voice);
    set_volume(bus_voice, 0);
    quiet := render(engine, 0.2);
    defer array_free(quiet);
    assert_that(rms(quiet, 2, 0, BLOCK * 2), less_than(0.001));
} @test

queue_plays_in_order_without_a_gap :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    a_samples := sine(500, 0.5, 0.3);
    b_samples := sine(1500, 0.5, 0.3);
    defer {
        array_free(a_samples);
        array_free(b_samples);
    }
    a := wav_from_samples(a_samples);
    b := wav_from_samples(b_samples);
    defer {
        close(*a);
        close(*b);
    }

    queue, err := make_soloud_queue(RATE, 1);
    expect(err.kind == .NONE);
    defer close(*queue);
    // Before the queue is playing, it can't take sounds.
    expect(play(queue, a).kind == .INVALID_PARAMETER);
    play(engine, queue, volume = 1);
    expect(play(queue, a).kind == .NONE);
    expect(play(queue, b).kind == .NONE);
    expect(queue_count(queue) == 2);
    expect(is_playing(queue, a));
    expect(!is_playing(queue, b));

    out := render(engine, 0.6);
    defer array_free(out);
    middle := out.count / 4;
    view :: (out: [] float32, first: int, frames: int) -> [] float32 {
        v: [] float32;
        v.data = out.data + first * 2;
        v.count = frames * 2;
        return v;
    }
    expect(near(frequency_of(view(out, 2048, 8000), 2, 0), 500, 5));
    expect(near(frequency_of(view(out, middle + 2048, 8000), 2, 0), 1500, 15));
} @test

// How loud each side is with a source straight ahead.
level_at :: (model: Attenuation_Model, distance: float64, min_distance: float64, max_distance: float64, rolloff: float64) -> left: float64, right: float64, overall: float64 {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.3);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_3d_listener(engine, .{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 });
    set_3d_min_max_distance(wav, cast(float32) min_distance, cast(float32) max_distance);
    set_3d_attenuation(wav, model, cast(float32) rolloff);
    voice := play_3d(engine, wav, .{ 0, 0, cast(float32) -distance });
    out := render(engine, 0.2);
    defer array_free(out);
    return rms(out, 2, 0), rms(out, 2, 1), cast(float64) overall_volume(voice);
}

each_distance_model_has_the_gain_of_its_formula :: (t: *Test) {
    Case :: struct { model: Attenuation_Model; distance, min_distance, max_distance, rolloff, gain: float64; }
    // SoLoud's documentation gives these formulas, with the distance d first kept between the two limits:
    //     INVERSE      min / (min + rolloff (d - min))
    //     LINEAR       1 - rolloff (d - min) / (max - min)
    //     EXPONENTIAL  (d / min) ^ -rolloff
    cases := Case.[
        .{ .NONE,        50,  1, 100, 1,   1 },
        .{ .INVERSE,     0.5, 1, 100, 1,   1 },        // nearer than the minimum: as at the minimum
        .{ .INVERSE,     2,   1, 100, 1,   0.5 },
        .{ .INVERSE,     10,  1, 100, 1,   0.1 },
        .{ .INVERSE,     10,  2, 100, 0.5, 1.0 / 3 },  // 2 / (2 + 0.5 * 8)
        .{ .INVERSE,     500, 1, 20,  1,   0.05 },     // farther than the maximum: as at the maximum
        .{ .LINEAR,      1,   1, 11,  1,   1 },
        .{ .LINEAR,      6,   1, 11,  1,   0.5 },
        .{ .LINEAR,      6,   1, 11,  0.5, 0.75 },
        .{ .LINEAR,      20,  1, 11,  0.8, 0.2 },
        .{ .EXPONENTIAL, 4,   1, 100, 1,   0.25 },
        .{ .EXPONENTIAL, 8,   2, 100, 1.5, 0.125 },    // 4 ^ -1.5
        .{ .EXPONENTIAL, 500, 1, 20,  1,   0.05 },
        // Where the formula is 0 / 0, there's no distance to fade over.
        .{ .LINEAR,      2,   2, 2,   1,   1 },
        .{ .LINEAR,      5,   2, 2,   1,   1 },
        .{ .INVERSE,     0,   0, 10,  1,   1 },
        .{ .EXPONENTIAL, 0,   0, 10,  1,   1 },
        .{ .INVERSE,     5,   0, 10,  1,   0 },        // 0 / 5
    ];
    for cases {
        full := level_at(.NONE, it.distance, 1, 100, 1);
        expect(above(full, 0.05));
        left, right, overall := level_at(it.model, it.distance, it.min_distance, it.max_distance, it.rolloff);
        expect(near(left / full, it.gain, 0.001));
        expect(near(right / full, it.gain, 0.001));
        expect(near(overall, it.gain, 0.001));  // and what overall_volume says is what's heard
    }
} @test

a_source_that_is_moved_gets_the_gain_of_its_new_distance :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_looping(wav);
    set_3d_listener(engine, .{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 });

    // Straight ahead at the minimum distance, then ten times as far: 1 / (1 + 1 * 9) = 0.1.
    voice := play_3d(engine, wav, .{ 0, 0, -1 });
    set_3d_min_max_distance(voice, 1, 1000);
    set_3d_attenuation(voice, .INVERSE, 1);
    update_3d_audio(engine);
    near_out := render(engine, 0.2);
    defer array_free(near_out);
    close_level := rms(near_out, 2, 0, BLOCK);
    assert_that(close_level, greater_than(0.05));

    set_3d_source_position(voice, .{ 0, 0, -10 });
    update_3d_audio(engine);
    far_out := render(engine, 0.2);
    defer array_free(far_out);
    far_level := rms(far_out, 2, 0, BLOCK);
    expect(near(far_level / close_level, 0.1, 0.001));
} @test

// What the README says to do for the volumes before the gain was fixed: the model's gain, squared.
twice_the_exponential_rolloff_is_the_gain_squared :: (t: *Test) {
    full := level_at(.NONE, 4, 1, 100, 1);
    expect(near(level_at(.EXPONENTIAL, 4, 1, 100, 2) / full, 0.25 * 0.25, 0.0005));
} @test

a_source_to_the_left_is_louder_on_the_left :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_3d_listener(engine, .{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 });

    voice := play_3d(engine, wav, .{ -5, 0, 0 });
    set_3d_min_max_distance(voice, 1, 1000);
    update_3d_audio(engine);
    out := render(engine, 0.2);
    defer array_free(out);
    left, right := rms(out, 2, 0, BLOCK), rms(out, 2, 1, BLOCK);
    assert_that(left, greater_than(0.05));
    assert_that(left, greater_than(right * 3));

    set_3d_source_position(voice, .{ 5, 0, 0 });
    update_3d_audio(engine);
    out2 := render(engine, 0.2);
    defer array_free(out2);
    assert_that(rms(out2, 2, 1, BLOCK), greater_than(rms(out2, 2, 0, BLOCK) * 3));
} @test

// The pitch of a 1000 Hz tone 5 ahead of the listener, and how fast its position moves. Speeds are along the line from the
// listener to the source: above zero, the source goes away, and the listener comes nearer.
doppler_of :: (source_speed: float32, listener_speed: float32, factor: float32 = 1) -> hertz: float64, speed: float64 {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    expect(set_3d_sound_speed(engine, 343).kind == .NONE);
    expect(near(get_3d_sound_speed(engine), 343, 0.001));
    set_3d_listener(engine, .{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 }, velocity = .{ 0, 0, -listener_speed });
    voice := play_3d(engine, wav, .{ 0, 0, -5 }, velocity = .{ 0, 0, -source_speed });
    set_3d_doppler_factor(voice, factor);
    update_3d_audio(engine);
    out := render(engine, 0.3);
    defer array_free(out);
    return frequency_of(out, 2, 0), stream_position(voice) / stream_time(voice);
}

doppler_raises_what_comes_nearer_and_lowers_what_goes_away :: (t: *Test) {
    Case :: struct { source, listener, factor: float32; ratio: float64; }
    // f' = f (c + listener) / (c + source), with c = 343 and the signs of doppler_of: 34.3 is a tenth of the speed of sound.
    cases := Case.[
        .{ 0,     0,     1,   1 },
        .{ -34.3, 0,     1,   1 / 0.9 },     // the source comes nearer
        .{ 34.3,  0,     1,   1 / 1.1 },     // the source goes away
        .{ 0,     34.3,  1,   1.1 },         // the listener comes nearer
        .{ 0,     -34.3, 1,   0.9 },         // the listener goes away
        .{ -34.3, 34.3,  1,   1.1 / 0.9 },   // each towards the other
        .{ 34.3,  34.3,  1,   1 },           // one behind the other, as fast
        .{ -34.3, 0,     0.5, 1 / 0.95 },    // half the effect
        .{ -34.3, 0,     0,   1 },           // none
        .{ 400,   0,     1,   343.0 / 743 }, // going away faster than sound is still heard
    ];
    for cases {
        hertz, speed := doppler_of(it.source, it.listener, it.factor);
        expect(near(hertz, 1000 * it.ratio, 5));
        expect(near(speed, it.ratio, 0.0001));
    }
} @test

// Such a sound never arrives, or all of it at once.
doppler_is_silent_at_the_speed_of_sound_and_above :: (t: *Test) {
    Case :: struct { source, listener: float32; }
    one_of_them := Case.[ .{ -343, 0 }, .{ -400, 0 }, .{ 0, -343 }, .{ 0, -400 } ];
    silent := true;
    for one_of_them {
        hertz, speed := doppler_of(it.source, it.listener);
        if !between(hertz, 0, 0) || !between(speed, 0, 0) silent = false;
    }
    expect(silent);
    if !silent return;  // upstream's code: it crashes below, where it divides 0 by 0

    // The factor counts: at half of it, 400 is 200, and at twice, 200 is 400. f' = f (c + listener) / (c + source).
    Scaled :: struct { source, listener, factor: float32; ratio: float64; }
    scaled := Scaled.[ .{ -400, 0, 0.5, 343.0 / 143 }, .{ 0, -400, 0.5, 143.0 / 343 }, .{ -200, 0, 2, 0 }, .{ 0, -200, 2, 0 } ];
    for scaled {
        _, speed := doppler_of(it.source, it.listener, it.factor);
        expect(near(speed, it.ratio, 0.0001));
    }

    both := Case.[ .{ -343, -343 }, .{ -400, -400 } ];
    for both {
        hertz, speed := doppler_of(it.source, it.listener);
        expect(hertz == 0 && speed == 0);
    }
    // The other way, one behind the other: no change.
    hertz, speed := doppler_of(400, 400);
    expect(near(hertz, 1000, 5));
    expect(near(speed, 1, 0.0001));
} @test @timeout(20) // a mistake here can leave the mixer in an endless loop

// Upstream mixes what the buffer still holds for such a voice: the voice before it, once more, or uninitialized memory.
a_voice_silenced_by_doppler_adds_nothing_to_the_others :: (t: *Test) {
    for channels: int.[1, 2] {
        engine := exact_engine(channels);
        defer close(*engine);
        samples := sine(1000, 0.5, 0.5);
        defer array_free(samples);
        // Both have two channels, so that each channel that isn't cleared is heard again.
        both := NewArray(samples.count * 2, float32);
        defer array_free(both);
        for samples { both[it_index] = it; both[samples.count + it_index] = it; }
        stereo, stereo_error := wav_from_samples(both, RATE, 2);
        defer close(*stereo);
        expect(stereo_error.kind == .NONE);
        play(engine, stereo);
        alone := render(engine, 0.1);
        defer array_free(alone);
        set_3d_listener(engine, .{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 });
        play_3d(engine, stereo, .{ 0, 0, -5 }, velocity = .{ 0, 0, 400 });
        out := render(engine, 0.1);
        defer array_free(out);
        for 0..channels - 1 {
            expect(above(rms(alone, channels, it), 0.2));
            expect(near(rms(out, channels, it), rms(alone, channels, it), 0.002));
        }
    }
} @test

// SoLoud reads a voice in blocks of 512 samples, and can't take a step longer than that. NaN isn't refused, as it's neither
// zero nor below.
a_play_speed_too_high_or_not_a_number_is_silent :: (t: *Test) {
    for speed: float32.[512.01, 513, 600, 1024, 2047, 2048, 3000, 4096, 5000, not_a_number(), infinity()] for tick: bool.[false, true] {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.5, 0.5);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        play(engine, wav);
        // An inaudible voice that keeps its place has a loop of its own in the mixer, and only 3D voices become inaudible.
        fast := play_3d(engine, wav, .{ 0, 0, -5 }, volume = ifx tick then 0 else 1);
        set_looping(fast);
        set_inaudible_behavior(fast, must_tick = tick, kill = false);
        expect(set_relative_play_speed(fast, speed).kind == .NONE);
        out := render(engine, 0.2);
        defer array_free(out);
        expect(near(rms(out, 2, 0), 0.5 / sqrt(2.0) * CENTER, 0.002));
    }
} @test @timeout(20) // upstream's mixer never returns

the_fastest_play_speed_still_plays :: (t: *Test) {
    for speed: float32.[500, 511.9, 512] {
        engine := exact_engine();
        defer close(*engine);
        samples := NewArray(RATE, float32);
        defer array_free(samples);
        for *samples it.* = 0.5;  // the same at any speed
        wav := wav_from_samples(samples);
        defer close(*wav);
        set_looping(wav);
        fast := play(engine, wav);
        expect(set_relative_play_speed(fast, speed).kind == .NONE);
        out := render(engine, 0.2);
        defer array_free(out);
        expect(near(rms(out, 2, 0, BLOCK), 0.5 * CENTER, 0.002));
    }
} @test @timeout(20) // it's at the edge of what never returns

// Just below the speed of sound: c / (c - 342.8) is 1715.
doppler_just_below_the_speed_of_sound_is_silent :: (t: *Test) {
    hertz, speed := doppler_of(-342.8, 0);
    expect(hertz == 0);
} @test @timeout(20) // upstream's mixer never returns

an_inaudible_loop_with_nothing_after_its_loop_point_ends :: (t: *Test) {
    Case :: struct { point: float64; speed: float32; }
    // The sound is 0.1 s long. At speed 2.5, SoLoud seeks 2.5 times as far as the loop point says, so 0.06 is past the end too.
    for Case.[ .{ 0.1, 1 }, .{ 0.2, 1 }, .{ 0.06, 2.5 } ] {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.5, 0.1);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        beside := sine(1000, 0.5, 0.5);
        defer array_free(beside);
        other := wav_from_samples(beside);
        defer close(*other);
        play(engine, other);
        looping := play_3d(engine, wav, .{ 0, 0, -5 }, volume = 0);
        set_looping(looping);
        set_loop_point(looping, it.point);
        set_inaudible_behavior(looping, must_tick = true, kill = false);
        expect(set_relative_play_speed(looping, it.speed).kind == .NONE);
        out := render(engine, 0.4);
        defer array_free(out);
        expect(near(rms(out, 2, 0), 0.5 / sqrt(2.0) * CENTER, 0.002));
    }
} @test @timeout(20) // upstream's mixer never returns

// ---- Loop points ------------------------------------------------------------------------------------------------------

// Samples with nothing regular in them, so that any other place in the sound is a different number.
scattered :: (count: int, channels := 1) -> [] float32 {
    samples := NewArray(count * channels, float32);
    state: u32 = 12345;
    for *samples {
        state = state * 1664525 + 1013904223;
        it.* = cast(float32) (cast(float64) (state >> 16) / 65536.0 - 0.5);
    }
    return samples;
}

// What a sound that loops to frame `loop` plays, written out: once through, then from `loop` to the end over and over.
// Channel after channel, as [wav_from_samples] takes them.
unrolled :: (samples: [] float32, channels: int, loop: int, frames: int) -> [] float32 {
    length := samples.count / channels;
    out := NewArray(frames * channels, float32);
    for channel: 0..channels - 1 for i: 0..frames - 1 {
        at := ifx i < length then i else loop + (i - length) % (length - loop);
        out[channel * frames + i] = samples[channel * length + at];
    }
    return out;
}

// A looping sound is rendered, and the same sound written out that doesn't loop. They must agree in every bit, at any speed,
// sample rate and resampler, with another voice beside them, and on a bus.
a_loop_point_plays_just_the_loop :: (t: *Test) {
    LENGTH :: 4410;
    play_one :: (samples: [] float32, channels: int, rate: int, loop: int, speed: float32, resampler: Soloud_Resampler, on_bus: bool) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        set_main_resampler(engine, resampler);
        beside_samples := sine(1000, 0.2, 1);
        defer array_free(beside_samples);
        beside := wav_from_samples(beside_samples);
        defer close(*beside);
        wav := wav_from_samples(samples, rate, channels);
        defer close(*wav);
        if loop >= 0 {
            set_looping(wav);
            set_loop_point(wav, cast(float64) loop / cast(float64) rate);
        }
        bus := make_soloud_bus();
        defer close(*bus);
        play(engine, beside);
        voice: Voice;
        if on_bus { play(engine, bus); play(bus, beside); voice = play(bus, wav, volume = 0.5, paused = true); }
        else voice = play(engine, wav, volume = 0.5, paused = true);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        set_pause(voice, false);
        return render(engine, 0.6);
    }
    compare :: (channels: int, rate: int, loop: int, speed: float32, resampler: Soloud_Resampler, on_bus: bool) {
        samples := scattered(LENGTH, channels);
        defer array_free(samples);
        long := unrolled(samples, channels, loop, 100000);
        defer array_free(long);
        looping := play_one(samples, channels, rate, loop, speed, resampler, on_bus);
        defer array_free(looping);
        reference := play_one(long, channels, rate, -1, speed, resampler, on_bus);
        defer array_free(reference);
        wrong := 0;
        for looping if it != reference[it_index] wrong += 1;
        if wrong || looping.count != reference.count {
            print("  % channels at % Hz, loop from frame %, speed %, %, bus %: % of % samples are wrong\n", channels, rate, loop, speed, resampler, on_bus, wrong, looping.count);
        }
        expect(wrong == 0 && looping.count == reference.count);
    }
    // 4409 is the last frame, and the last few hundred are nearer to the end than a block.
    for loop: int.[0, 1, 100, 2205, 3087, 4000, 4400, 4409] for speed: float32.[1, 0.5, 0.9, 1.5, 2.5]
        compare(1, RATE, loop, speed, .LINEAR, false);
    for rate: int.[8000, 11025, 22050, 48000, 96000] for speed: float32.[1, 0.7, 1.5] compare(1, rate, 3087, speed, .LINEAR, false);
    for resampler: Soloud_Resampler.[.POINT, .LINEAR, .CATMULLROM] for channels: int.[1, 2] for on_bus: bool.[false, true]
        compare(channels, RATE, 2205, 1.3, resampler, on_bus);
    // Frames whose time in seconds, times the rate, comes out a little below the frame.
    tried := 0;
    for loop: 1..LENGTH - 1 {
        if floor(cast(float64) loop / 48000.0 * 48000.0) == cast(float64) loop continue;  // no NaN: whole numbers
        compare(1, 48000, loop, 1, .LINEAR, false);
        tried += 1;
        if tried == 10 break;
    }
    expect(tried == 10);
} @test

// A stream is read and sought by other code than a sound in memory.
a_stream_loops_like_a_sound_in_memory :: (t: *Test) {
    LENGTH :: 4410;
    play_one :: (file: [] u8, loop: int, speed: float32) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        stream, error := load_wav_stream(file);
        defer close(*stream);
        expect(error.kind == .NONE);
        if loop >= 0 {
            set_looping(stream);
            set_loop_point(stream, cast(float64) loop / cast(float64) RATE);
        }
        voice := play(engine, stream, paused = true);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        set_pause(voice, false);
        return render(engine, 0.5);
    }
    // 16-bit samples as a file has them, so one channel after the other within a frame.
    file_of :: (samples: [] float32, channels: int) -> [] u8 {
        frames := samples.count / channels;
        values := NewArray(samples.count, s16);
        defer array_free(values);
        for i: 0..frames - 1 for channel: 0..channels - 1 {
            values[i * channels + channel] = cast(s16) (samples[channel * frames + i] * 30000);
        }
        return wav_bytes(values, cast(u16) channels, RATE);
    }
    for channels: int.[1, 2] for loop: int.[0, 15, 2205, 4000, 4409] for speed: float32.[1, 1.5] {
        samples := scattered(LENGTH, channels);
        defer array_free(samples);
        long := unrolled(samples, channels, loop, 60000);
        defer array_free(long);
        file := file_of(samples, channels);
        defer array_free(file);
        long_file := file_of(long, channels);
        defer array_free(long_file);
        looping := play_one(file, loop, speed);
        defer array_free(looping);
        reference := play_one(long_file, -1, speed);
        defer array_free(reference);
        expect(above(rms(reference, 2, 1, 0, 2900), 0.05));
        wrong := 0;
        for looping if it != reference[it_index] wrong += 1;
        if wrong print("  a stream of % channels, loop from frame %, speed %: % of % samples are wrong\n", channels, loop, speed, wrong, looping.count);
        expect(wrong == 0);
    }
} @test @timeout(20)

// Each format has a decoder of its own. The same file loaded whole is the reference: that its loops are right is tested above.
// The files are noise, two channels of 0.25 s, made for this with ffmpeg 9.1 (all with -map_metadata -1 -fflags +bitexact
// -flags:a +bitexact):
//     ffmpeg -f lavfi -i "anoisesrc=d=0.25:a=0.3:r=44100:seed=7" -f lavfi -i "anoisesrc=d=0.25:a=0.3:r=44100:seed=8"
//            -filter_complex "[0][1]amerge=inputs=2" -sample_fmt s16 noise.flac
//     ffmpeg -i noise.flac -b:a 64k noise.mp3
//     ffmpeg -i noise.flac -c:a libvorbis -q:a 0 noise.ogg
compressed_streams_loop_and_seek_like_sounds_in_memory :: (t: *Test) {
    play_one :: (source: Audio_Source, loop: int, speed: float32) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        set_looping(source);
        set_loop_point(source, cast(float64) loop / cast(float64) RATE);
        voice := play(engine, source, paused = true);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        set_pause(voice, false);
        return render(engine, 0.6);
    }
    seek_one :: (source: Audio_Source, to: int, speed: float32) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        voice := play(engine, source, paused = true);
        expect(seek(voice, (cast(float64) to + 0.5) / cast(float64) RATE).kind == .NONE);  // the middle of the frame, as it rounds down
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        set_pause(voice, false);
        return render(engine, 0.1);
    }
    for name: string.["noise.flac", "noise.mp3", "noise.ogg"] {
        path := tprint("%data/%", #filepath, name);
        wav, wav_error := load_wav(path);
        defer close(*wav);
        stream, stream_error := load_wav_stream(path);
        defer close(*stream);
        expect(wav_error.kind == .NONE && stream_error.kind == .NONE);
        expect(near(length(stream), length(wav), 0.0001));
        for loop: int.[0, 1, 1000, 5000, 5001, 10000] for speed: float32.[1, 1.5] {
            reference := play_one(wav, loop, speed);
            defer array_free(reference);
            looping := play_one(stream, loop, speed);
            defer array_free(looping);
            expect(above(rms(reference, 2, 1, RATE / 2), 0.01));
            wrong := 0;
            for looping if it != reference[it_index] wrong += 1;
            if wrong print("  %, loop from frame %, speed %: % of % samples are wrong\n", name, loop, speed, wrong, looping.count);
            expect(wrong == 0);
        }
        // A loop point past the end, at 1 s: once through, then nothing, not even the last sample again.
        past := play_one(stream, RATE, 1);
        defer array_free(past);
        expect(above(rms(past, 2, 0, 0, RATE / 5), 0.01));
        expect(rms(past, 2, 0, RATE * 2 / 5) == 0);
        set_looping(wav, false);
        set_looping(stream, false);
        for to: int.[0, 1, 1000, 5000, 5001, 10000] {
            reference := seek_one(wav, to, 1);
            defer array_free(reference);
            sought := seek_one(stream, to, 1);
            defer array_free(sought);
            same := true;
            for sought if it != reference[it_index] same = false;
            expect(same);
        }
    }
} @test @timeout(20)

// Where the sound is after it, at any play speed. A sound in memory goes wrong there: see the README.
a_stream_seeks_to_the_right_place_at_any_speed :: (t: *Test) {
    samples := scattered(RATE);
    defer array_free(samples);
    ints := NewArray(RATE, s16);
    defer array_free(ints);
    for samples ints[it_index] = cast(s16) (it * 30000);
    file := wav_bytes(ints, 1, RATE);
    defer array_free(file);
    for speed: float32.[0.5, 1, 2] {
        engine := exact_engine();
        defer close(*engine);
        stream, error := load_wav_stream(file);
        defer close(*stream);
        expect(error.kind == .NONE);
        voice := play(engine, stream, paused = true);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        expect(seek(voice, 0.25 + 0.5 / cast(float64) RATE).kind == .NONE);
        expect(set_relative_play_speed(voice, 1).kind == .NONE);
        set_pause(voice, false);
        out := render(engine, 0.1);
        defer array_free(out);
        rest: [] float32;
        rest.data = samples.data + RATE / 4;
        rest.count = RATE / 10 - 10;
        expect(near(worst_difference(out, rest, CENTER * 30000.0 / 32768.0), 0, 0.0001));
    }
} @test

// At the normal speed, what comes out is the samples themselves, which needs nothing of SoLoud's to compare with.
a_loop_point_plays_the_samples_after_it :: (t: *Test) {
    for loop: int.[0, 1, 2205, 4000, 4409] {
        engine := exact_engine();
        defer close(*engine);
        samples := scattered(4410);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        set_looping(wav);
        set_loop_point(wav, cast(float64) loop / cast(float64) RATE);
        play(engine, wav);
        out := render(engine, 0.5);
        defer array_free(out);
        long := unrolled(samples, 1, loop, RATE);
        defer array_free(long);
        expect(near(worst_difference(out, long, CENTER), 0, 0.0001));
    }
} @test

the_position_stays_in_the_loop :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := scattered(4410);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_looping(wav);
    set_loop_point(wav, 0.05);
    voice := play(engine, wav);
    block: [BLOCK * 2] float32;
    for 1..40 {
        mix(engine, block);
        // The sound is 0.1 s long, and the position goes on in whole blocks.
        position := stream_position(voice);
        expect(between(position, 2048.0 / RATE - 0.0001, 0.1 + 2048.0 / RATE));
    }
    expect(loop_count(voice) > 30);
} @test

// An inaudible voice that keeps its place is looped by other code. When it's heard again, it must be at the right place.
an_inaudible_loop_keeps_its_place :: (t: *Test) {
    play_one :: (samples: [] float32, loop: int, speed: float32) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        wav := wav_from_samples(samples);
        defer close(*wav);
        if loop >= 0 {
            set_looping(wav);
            set_loop_point(wav, cast(float64) loop / cast(float64) RATE);
        }
        voice := play_3d(engine, wav, .{ 0, 0, -5 }, volume = 0);
        set_inaudible_behavior(voice, must_tick = true, kill = false);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        silent := render(engine, 0.3);
        array_free(silent);
        set_volume(voice, 1);
        update_3d_audio(engine);
        return render(engine, 0.3);
    }
    // 15 is a frame whose time, times the rate, comes out a little below it, and 4400 is nearer to the end than a block.
    for loop: int.[0, 15, 2205, 4000, 4400] for speed: float32.[1, 1.5, 2.5] {
        samples := scattered(4410);
        defer array_free(samples);
        long := unrolled(samples, 1, loop, 100000);
        defer array_free(long);
        looping := play_one(samples, loop, speed);
        defer array_free(looping);
        reference := play_one(long, -1, speed);
        defer array_free(reference);
        expect(above(rms(looping, 2, 0), 0.05));
        same := looping.count == reference.count;
        for looping if it != reference[it_index] same = false;
        expect(same);
    }
} @test

seeking_before_the_start_goes_to_the_start :: (t: *Test) {
    samples := scattered(RATE);
    defer array_free(samples);
    ints := NewArray(RATE, s16);
    defer array_free(ints);
    for samples ints[it_index] = cast(s16) (it * 30000);
    file := wav_bytes(ints, 1, RATE);
    defer array_free(file);
    for stream: bool.[false, true] for back: float64.[-1, -0.001, -1.0e300, cast(float64) not_a_number(), 0] {
        engine := exact_engine();
        defer close(*engine);
        wav := wav_from_samples(samples);
        defer close(*wav);
        streamed, error := load_wav_stream(file);
        defer close(*streamed);
        expect(error.kind == .NONE);
        source: Audio_Source = wav;
        if stream source = streamed;
        voice := play(engine, source);
        before := render(engine, 0.3);
        array_free(before);
        expect(seek(voice, back).kind == .NONE);
        out := render(engine, 0.3);
        defer array_free(out);
        scale := ifx stream then 30000.0 / 32768.0 else 1.0;  // a 16-bit file has them that much quieter
        // It may take a block until what was read ahead is played, then it must be the start: 512 samples, at most two blocks.
        found := false;
        for shift: 0..1100 {
            same := true;
            for i: 0..999 if !between(cast(float64) out[(shift + i) * 2] - CENTER * scale * cast(float64) samples[i], -0.0001, 0.0001) { same = false; break; }
            if same { found = true; break; }
        }
        expect(found);
    }
} @test

// Each sample says where in the sound it is, so that what's heard tells the place, at any speed and whatever the resampler does
// between two of them.
ruler :: (frames: int) -> [] float32 {
    samples := NewArray(frames, float32);
    for *samples it.* = cast(float32) (0.1 + 0.8 * cast(float64) it_index / cast(float64) frames);
    return samples;
}

seek_goes_to_the_place_at_any_speed :: (t: *Test) {
    SECONDS :: 4;
    Voice_State :: enum { PLAYING; PAUSED; NEW; }
    // Plays `from` seconds of the sound at `speed`, seeks, and gives the place, in seconds, where what's heard goes on.
    place_after :: (rate: int, speed: float32, from: float64, to: float64, state: Voice_State, stream: bool, loop: bool) -> place: float64, later: float64, reported: float64 {
        engine := exact_engine();
        defer close(*engine);
        samples := ruler(SECONDS * rate);
        defer array_free(samples);
        wav: Soloud_Wav;
        streamed: Soloud_Wav_Stream;
        defer { close(*wav); close(*streamed); }
        source: Audio_Source;
        if stream {
            ints := NewArray(samples.count, s16);
            defer array_free(ints);
            for samples ints[it_index] = cast(s16) (it * 32768);
            file := wav_bytes(ints, 1, cast(u32) rate);
            defer array_free(file);
            streamed = load_wav_stream(file);
            source = streamed;
        } else {
            wav = wav_from_samples(samples, rate);
            source = wav;
        }
        if loop { set_looping(source); set_loop_point(source, 1); }
        voice := play(engine, source, paused = true);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        if state != .NEW {
            set_pause(voice, false);
            // An odd number of frames, so that it's in the middle of a block that has been read.
            frames := cast(int) (from / speed * RATE);
            frames |= 1;
            before := NewArray(frames * 2, float32);
            defer array_free(before);
            mix(engine, before);
            if state == .PAUSED set_pause(voice, true);
        }
        expect(seek(voice, to).kind == .NONE);
        reported := stream_position(voice);
        set_pause(voice, false);
        out := render(engine, 0.5);
        defer array_free(out);
        // What had been read before is heard first: two blocks of 512 samples at most. Then it must go on at the place.
        where :: (value: float32) -> float64 { return (cast(float64) value / CENTER - 0.1) / 0.8 * SECONDS; }
        skip := cast(int) (1024.0 / cast(float64) rate / speed * RATE) + 2;
        place := where(out[skip * 2]);
        later := where(out[(out.count / 2 - 1) * 2]);
        return place, later, reported;
    }
    Case :: struct { from, to: float64; }
    cases := Case.[ .{ 0.5, 2 }, .{ 0.5, 1 }, .{ 2, 0.5 }, .{ 1.5, 0 }, .{ 1, 1.01 } ];
    for stream: bool.[false, true] for rate: int.[RATE, 22050, 48000] for speed: float32.[0.5, 0.8, 1.5, 2, 2.7] for state: Voice_State.[.PLAYING, .PAUSED, .NEW] for loop: bool.[false, true] for c: cases {
        place, later, reported := place_after(rate, speed, c.from, c.to, state, stream, loop);
        // By then, up to `skip` frames of the new place have been heard, and none if nothing was read before.
        most := (1024.0 / cast(float64) rate / speed + 3.0 / RATE) * speed;
        ok := between(place, c.to - 0.0005, c.to + most + 0.0005);
        if !ok print("  stream %, % Hz, speed %, %, loop %, from % to %: it's at %, not from % to %\n", stream, rate, speed, state, loop, c.from, c.to, place, c.to, c.to + most);
        expect(ok);
        expect(near(reported, c.to, 0.0001));
        // And it goes on from there at its speed, if it doesn't come to the end. SoLoud's resampler skips less than one step in
        // each block of 512 samples, so it's that much faster at most, with or without seeking.
        rest := 0.5 * cast(float64) speed;
        faster := cast(float64) speed * cast(float64) rate / cast(float64) RATE / 512;
        if c.to + rest * (1 + faster) < SECONDS expect(between(later, c.to + rest - most, c.to + rest * (1 + faster) + 0.0005));
    }
} @test @timeout(60)

// With a loop point, what comes after the end is the loop, also after seeking.
seek_in_a_looping_sound_keeps_the_loop :: (t: *Test) {
    for speed: float32.[0.8, 1, 2] {
        engine := exact_engine();
        defer close(*engine);
        samples := ruler(RATE);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        set_looping(wav);
        set_loop_point(wav, 0.5);
        voice := play(engine, wav);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        before := render(engine, 0.2);
        array_free(before);
        expect(seek(voice, 0.9).kind == .NONE);
        out := render(engine, 1);
        defer array_free(out);
        // 0.1 s of the sound is left, then it's from 0.5 s on: never before that, and up to the end.
        begins, ends, all_in_it := false, false, true;
        for i: RATE / 10..out.count / 2 - 1 {
            place := (cast(float64) out[i * 2] / CENTER - 0.1) / 0.8;
            if !between(place, 0.499, 1.001) all_in_it = false;
            if between(place, 0.499, 0.501) begins = true;
            if between(place, 0.999, 1.001) ends = true;
        }
        expect(begins && ends && all_in_it);
    }
} @test

seeking_past_the_end_ends_the_sound :: (t: *Test) {
    samples := scattered(RATE);
    defer array_free(samples);
    ints := NewArray(RATE, s16);
    defer array_free(ints);
    for samples ints[it_index] = cast(s16) (it * 30000);
    file := wav_bytes(ints, 1, RATE);
    defer array_free(file);
    for far: float64.[1, 5, 48700, 1.0e6, 1.0e300, cast(float64) infinity()] for which: string.["memory", "wav", "noise.flac", "noise.mp3", "noise.ogg"] for speed: float32.[0.5, 1, 2] {
        engine := exact_engine();
        defer close(*engine);
        wav: Soloud_Wav;
        stream: Soloud_Wav_Stream;
        defer { close(*wav); close(*stream); }
        source: Audio_Source;
        if which == {
            case "memory"; wav = wav_from_samples(samples); source = wav;
            case "wav";    stream = load_wav_stream(file);  source = stream;
            case;          stream = load_wav_stream(tprint("%data/%", #filepath, which)); source = stream;
        }
        voice := play(engine, source);
        expect(set_relative_play_speed(voice, speed).kind == .NONE);
        expect(seek(voice, far).kind == .NONE);
        out := render(engine, 0.3);
        defer array_free(out);
        expect(!is_valid(voice));
        expect(rms(out, 2, 0) == 0);
    }
} @test @timeout(20) // a mistake here can take for ever

a_loop_point_before_the_start_loops_the_whole :: (t: *Test) {
    samples := scattered(4410);
    defer array_free(samples);
    long := unrolled(samples, 1, 0, RATE);
    defer array_free(long);
    for point: float64.[-1, -0.001, cast(float64) not_a_number()] {
        engine := exact_engine();
        defer close(*engine);
        wav := wav_from_samples(samples);
        defer close(*wav);
        set_looping(wav);
        set_loop_point(wav, point);
        play(engine, wav);
        out := render(engine, 0.5);
        defer array_free(out);
        expect(near(worst_difference(out, long, CENTER), 0, 0.0001));
    }
} @test @timeout(20)

// A loop point that no sound has ends the sound, and the others go on.
a_loop_point_that_is_no_place_is_silent :: (t: *Test) {
    for point: float64.[1.0e6, 1.0e300, cast(float64) infinity()] {
        engine := exact_engine();
        defer close(*engine);
        samples := scattered(4410);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        beside_samples := sine(1000, 0.5, 1);
        defer array_free(beside_samples);
        beside := wav_from_samples(beside_samples);
        defer close(*beside);
        play(engine, beside);
        set_looping(wav);
        set_loop_point(wav, point);
        play(engine, wav);
        out := render(engine, 0.5);
        defer array_free(out);
        expect(near(rms(out, 2, 0, RATE / 5), 0.5 / sqrt(2.0) * CENTER, 0.002));
    }
} @test @timeout(20) // a mistake here can leave the mixer in an endless loop

// ---- Many voices ------------------------------------------------------------------------------------------------------

more_voices_that_must_tick_than_can_be_active :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    expect(max_active_voice_count(engine) == 16);
    for 1..20 set_inaudible_behavior(play(engine, wav, volume = 0.05), must_tick = true, kill = false);
    out := render(engine, 0.2);
    defer array_free(out);
    one := 0.05 * 0.5 / sqrt(2.0) * CENTER;
    expect(near(rms(out, 2, 0), 16 * one, 0.002));  // as many as can be active, and they're in step

    expect(set_max_active_voice_count(engine, 20).kind == .NONE);
    all := render(engine, 0.2);
    defer array_free(all);
    expect(active_voice_count(engine) == 20);
} @test

more_than_16_buses :: (t: *Test) {
    // What `count` buses play, each with one voice on it.
    level_of :: (count: int, max_active: int) -> float64 {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.5, 0.5);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        if max_active expect(set_max_active_voice_count(engine, max_active).kind == .NONE);
        buses: [..] Soloud_Bus;
        defer { for * buses close(it); array_free(buses); }
        for 1..count {
            bus := make_soloud_bus();
            array_add(*buses, bus);
            play(engine, bus);
            play(bus, wav, volume = 0.05);
        }
        out := render(engine, 0.2);
        defer array_free(out);
        expect(all_finite_and_at_most(out, 1));
        return rms(out, 2, 0, BLOCK);
    }
    one := level_of(1, 0);
    expect(above(one, 0.005));
    level_of(17, 0);  // the buses take all 16 places, so nothing on them is mixed, but it mustn't crash
    expect(near(level_of(17, 34) / one, 17, 0.1));
} @test

more_than_256_active_voices :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := sine(1000, 0.5, 0.5);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    expect(set_max_active_voice_count(engine, 1000).kind == .NONE);
    for 1..1000 play(engine, wav, volume = 0.001);
    out := render(engine, 0.2);
    defer array_free(out);
    expect(active_voice_count(engine) == 1000);
    expect(near(rms(out, 2, 0), 0.5 / sqrt(2.0) * CENTER, 0.002));
} @test

// What the README says to do for the direction before it was fixed.
a_doppler_factor_of_minus_one_turns_it_around :: (t: *Test) {
    _, fast := doppler_of(-400, 0);
    expect(fast == 0);
    if fast != 0 return;  // upstream's code: with a factor below zero, its mixer never returns

    hertz, speed := doppler_of(-34.3, 0, -1);
    expect(near(hertz, 1000 / 1.1, 5));
    expect(near(speed, 1 / 1.1, 0.0001));
    hertz, speed = doppler_of(0, 34.3, -1);
    expect(near(hertz, 900, 5));
    expect(near(speed, 0.9, 0.0001));
} @test @timeout(20) // a mistake here can leave the mixer in an endless loop

distance_delay_is_the_way_from_the_listener :: (t: *Test) {
    // 34.3 away at 343 a second is 0.1 s: 4410 frames.
    for clocked: bool.[false, true] for relative: bool.[false, true] {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.5, 0.3);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        set_3d_distance_delay(wav);
        set_3d_listener_relative(wav, relative);
        expect(set_3d_sound_speed(engine, 343).kind == .NONE);
        set_3d_listener(engine, .{ 100, 200, 300 }, .{ 0, 0, -1 }, .{ 0, 1, 0 });
        place := Vector3.{ 9.8, 14.7, 29.4 };  // 4.9 times (2, 3, 6), which is 7 long
        if !relative place = .{ 109.8, 214.7, 329.4 };
        if clocked play_3d_clocked(engine, 1, wav, place);
        else play_3d(engine, wav, place);
        out := render(engine, 0.3);
        defer array_free(out);
        first := 0;
        while first < out.count / 2 && out[first * 2 + 1] == 0 first += 1;
        expect(near(cast(float64) first, 4410, 3));  // the tone starts at 0, and the resampler is a frame late
    }
} @test

// ---- NaN and infinity -----------------------------------------------------------------------------------------------------

not_a_number :: () -> float32 { zero: float32; return zero / zero; }
infinity :: () -> float32 { zero: float32; return 1 / zero; }

all_finite_and_at_most :: (samples: [] float32, limit: float32) -> bool {
    for samples if !between(it, -limit, limit) return false;
    return true;
}

a_voice_with_no_finite_volume_is_silent_and_the_others_go_on :: (t: *Test) {
    samples := sine(1000, 0.5, 0.5);
    defer array_free(samples);
    for channels: int.[1, 2] for bad: float32.[not_a_number(), infinity(), -infinity()] for what: 0..3 {
        engine := exact_engine(channels);
        defer close(*engine);
        wav := wav_from_samples(samples);
        defer close(*wav);
        play(engine, wav);
        if what == {
            case 0; play(engine, wav, volume = bad);
            case 1; set_volume(play(engine, wav), bad);
            case 2; play_3d(engine, wav, .{ bad, 0, 0 });
            case 3; set_pan_absolute(play(engine, wav), bad, bad);
        }
        out := render(engine, 0.2);
        defer array_free(out);
        // A voice that was already playing fades to nothing over the first block, so until then there can be two.
        expect(all_finite_and_at_most(out, 2 * 0.5 * 0.7072));
        if what == 0 && bad < 0 continue;  // a volume below zero means the source's own, so both play
        expected := 0.5 / sqrt(2.0) * CENTER;
        fades := what == 1 || what == 3;
        expect(near(rms(out, channels, 0, ifx fades then BLOCK else 0), expected, 0.002));
    }
} @test @timeout(20) // a position that isn't finite can do the same, through Doppler

no_sample_that_is_not_finite_reaches_the_output :: (t: *Test) {
    for flags: Soloud_Flags.[cast(Soloud_Flags) 0, .CLIP_ROUNDOFF] for bad: float32.[not_a_number(), infinity(), -infinity()] {
        engine: Soloud;
        err := init(*engine, .NULL_DRIVER, flags, RATE, BLOCK, 2);
        expect(err.kind == .NONE);
        defer close(*engine);
        set_post_clip_scaler(engine, 1);
        samples := sine(1000, 0.5, 0.5);
        defer array_free(samples);
        for 3000..3099 samples[it] = bad;
        wav := wav_from_samples(samples);
        defer close(*wav);
        play(engine, wav);
        out := render(engine, 0.2);
        defer array_free(out);
        expect(all_finite_and_at_most(out, 0.5));
        for 3002..3099 expect(out[it * 2] == 0 && out[it * 2 + 1] == 0);
        expect(above(rms(out, 2, 0, 0, 2900), 0.2) && above(rms(out, 2, 0, 3200, 8000), 0.2));  // before and after it, the tone plays
    }
} @test

// Loud, but finite: the sum of two isn't.
voices_whose_sum_is_not_finite_are_silence :: (t: *Test) {
    engine := exact_engine();
    defer close(*engine);
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    for *samples it.* = 1;
    wav := wav_from_samples(samples);
    defer close(*wav);
    for 1..2 play(engine, wav, volume = 3.0e38);  // 0.707 of it on each side is 2.1e38, and the largest number is 3.4e38
    out := render(engine, 0.2);
    defer array_free(out);
    view: [] float32;
    view.data = out.data + BLOCK * 2;  // the first block has the resampler's late start
    view.count = out.count - BLOCK * 2;
    expect(all_finite_and_at_most(view, 0));
} @test

// A filter that keeps what it's given, such as an echo, would be silent for good once it has kept a NaN.
a_sample_that_is_not_finite_leaves_no_trace_in_a_filter :: (t: *Test) {
    Where :: enum { VOICE; BUS; ENGINE; }
    // A tone with `bad` at one place, and another tone beside it, through a filter.
    filtered :: (filter: Soloud_Filter, place: Where, bad: float32) -> [] float32 {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.2, 1);
        defer array_free(samples);
        good := wav_from_samples(samples);
        defer close(*good);
        samples[3000] = bad;
        wav := wav_from_samples(samples);
        defer close(*wav);
        bus := make_soloud_bus();
        defer close(*bus);
        if place == {
            case .VOICE;  set_filter(wav, 0, filter);
            case .BUS;    set_filter(bus, 0, filter);
            case .ENGINE; set_global_filter(engine, 0, filter);
        }
        play(engine, good);
        if place == .BUS { play(engine, bus); play(bus, wav); }
        else play(engine, wav);
        return render(engine, 0.5);
    }
    echo := make_echo_filter(0.05, 0.5);
    biquad := make_biquad_filter(.LOWPASS, 2000, 1);
    freeverb := make_freeverb_filter();
    dc := make_dc_removal_filter();
    flanger := make_flanger_filter();
    bass := make_bassboost_filter();
    defer { close(*echo); close(*biquad); close(*freeverb); close(*dc); close(*flanger); close(*bass); }
    for filter: Soloud_Filter.[echo, biquad, freeverb, dc, flanger, bass] for place: Where.[.VOICE, .BUS, .ENGINE] {
        // A NaN must do just what a 0 does in its place.
        zero := filtered(filter, place, 0);
        defer array_free(zero);
        expect(above(rms(zero, 2, 0, RATE / 4), 0.05));
        for bad: float32.[not_a_number(), infinity(), -infinity()] {
            out := filtered(filter, place, bad);
            defer array_free(out);
            same := out.count == zero.count;
            for out if it != zero[it_index] same = false;
            expect(same);
        }
    }
} @test

// A filter that makes NaN by itself is silent, and only what goes through it.
a_filter_that_makes_nan_silences_only_its_own :: (t: *Test) {
    for global: bool.[false, true] {
        engine := exact_engine();
        defer close(*engine);
        samples := sine(1000, 0.5, 0.5);
        defer array_free(samples);
        wav := wav_from_samples(samples);
        defer close(*wav);
        filter := make_biquad_filter(.LOWPASS, 2000, 1);
        defer close(*filter);
        bus := make_soloud_bus();
        defer close(*bus);
        play(engine, bus);
        play(bus, wav);
        clean := render(engine, 0.1);
        defer array_free(clean);
        if global {
            set_global_filter(engine, 0, filter);
            set_filter_parameter(engine, 0, Biquad_Param.FREQUENCY, not_a_number());
        } else {
            broken := wav_from_samples(samples);
            defer close(*broken);
            set_filter(broken, 0, filter);
            voice := play(bus, broken);
            set_filter_parameter(voice, 0, Biquad_Param.FREQUENCY, not_a_number());
            out := render(engine, 0.1);
            defer array_free(out);
            expect(near(rms(out, 2, 0), rms(clean, 2, 0), 0.002));
            continue;
        }
        out := render(engine, 0.1);
        defer array_free(out);
        expect(all_finite_and_at_most(out, 0));
    }
} @test

a_global_volume_or_scaler_that_is_not_finite_is_silence :: (t: *Test) {
    samples := sine(1000, 0.5, 0.5);
    defer array_free(samples);
    for scaler: bool.[false, true] for bad: float32.[not_a_number(), infinity(), -infinity()] {
        engine := exact_engine();
        defer close(*engine);
        wav := wav_from_samples(samples);
        defer close(*wav);
        play(engine, wav);
        if scaler set_post_clip_scaler(engine, bad);
        else      set_global_volume(engine, bad);
        out := render(engine, 0.1);
        defer array_free(out);
        expect(all_finite_and_at_most(out, 0));
        if scaler set_post_clip_scaler(engine, 1);
        else      set_global_volume(engine, 1);
        after := render(engine, 0.1);
        defer array_free(after);
        expect(near(rms(after, 2, 0), 0.5 / sqrt(2.0) * CENTER, 0.002));
    }
} @test

// ---- Lifetimes --------------------------------------------------------------------------------------------------------

sources_may_outlive_their_engine :: (t: *Test) {
    samples := sine(1000, 0.5, 0.2);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    speech := make_soloud_speech("Hello");
    bus := make_soloud_bus();
    queue := make_soloud_queue();

    first := exact_engine();
    play(first, wav);
    play(first, speech);
    play(first, bus);
    play(first, queue);
    close(*first);

    // A new engine, quite possibly at the same address. A stale source must not stop one of its voices.
    second := exact_engine();
    defer close(*second);
    other := wav_from_samples(samples);
    defer close(*other);
    set_looping(other);
    voice := play(second, other);

    close(*wav);
    close(*speech);
    close(*bus);
    close(*queue);
    expect(is_valid(voice));
} @test

// ---- Errors -----------------------------------------------------------------------------------------------------------

errors_are_readable :: (t: *Test) {
    expect_equal(error_string(.NONE), "No error");
    expect_equal(error_string(.INVALID_PARAMETER), "Some parameter is invalid");
    expect_equal(error_string(.FILE_NOT_FOUND), "File not found");
    expect_equal(error_string(.FILE_LOAD_FAILED), "File found, but could not be loaded");
    expect_equal(error_string(.OUT_OF_MEMORY), "Out of memory");

    wav, err := load_wav("/no/such/file.wav");
    defer close(*wav);
    expect(err.kind == .FILE_NOT_FOUND);
    expect_equal(err.message, "File not found");

    stream, stream_err := load_wav_stream("/no/such/file.ogg");
    defer close(*stream);
    expect(stream_err.kind == .FILE_NOT_FOUND);
} @test

bad_data_is_refused :: (t: *Test) {
    garbage: [256] u8;
    for *garbage it.* = cast(u8) ((it_index * 37) & 0xff);
    empty: [] u8;
    no_samples: [] float32;

    a, a_err := load_wav(garbage);
    expect(a_err.kind == .FILE_LOAD_FAILED);
    expect(a_err.message.count > 0);
    b, b_err := load_wav(empty);
    expect(b_err.kind == .INVALID_PARAMETER);
    c, c_err := wav_from_samples(no_samples);
    expect(c_err.kind == .INVALID_PARAMETER);
    one: [1] float32;
    d, d_err := wav_from_samples(one, channels = 0);
    expect(d_err.kind == .INVALID_PARAMETER);
    e, e_err := load_wav_stream(garbage);
    expect(e_err.kind == .FILE_LOAD_FAILED);
    defer {
        close(*a);
        close(*b);
        close(*c);
        close(*d);
        close(*e);
    }

    monotone := make_monotone();
    ted := make_ted_sid();
    defer {
        close(*monotone);
        close(*ted);
    }
    expect(load(monotone, garbage).kind == .FILE_LOAD_FAILED);
    expect(load(ted, garbage).kind == .FILE_LOAD_FAILED);

    sfxr, sfxr_err := make_sfxr(cast(Sfxr_Preset) 99);
    defer close(*sfxr);
    expect(sfxr_err.kind == .INVALID_PARAMETER);
    expect(load_params(sfxr, garbage).kind == .FILE_LOAD_FAILED);
    expect(load_params(sfxr, "/no/such/params.sfx").kind == .FILE_NOT_FOUND);
} @test

bad_engine_arguments_are_refused :: (t: *Test) {
    engine: Soloud;
    err := init(*engine, .NULL_DRIVER, channels = 3);
    expect(err.kind == .INVALID_PARAMETER);
    expect(engine.ptr == null);
    err = init(*engine, .NULL_DRIVER, buffer_size = 16);
    expect(err.kind == .INVALID_PARAMETER);
    // A backend this build doesn't have.
    err = init(*engine, .SDL2);
    expect(err.kind == .NOT_IMPLEMENTED);
    expect(engine.ptr == null);

    close(*engine); // harmless

    expect(init(*engine, .NULL_DRIVER).kind == .NONE);
    defer close(*engine);
    expect(backend_id(engine) == .NULL_DRIVER);
    expect_equal(backend_name(engine), "null driver");
    expect(soloud_version() == 202002);

    samples := sine(1000, 0.5, 0.1);
    defer array_free(samples);
    wav := wav_from_samples(samples);
    defer close(*wav);
    voice := play(engine, wav);
    expect(set_relative_play_speed(voice, 0).kind == .INVALID_PARAMETER);
    expect(!is_valid(Voice.{}));
    silent_bus := make_soloud_bus();
    defer close(*silent_bus);
    expect(!is_valid(play(silent_bus, wav)));
} @test

init_or_null_always_ends_up_with_an_engine :: (t: *Test) {
    // Headless machines get the null driver and machines with sound don't, so the check is that it works either way.
    engine: Soloud;
    is_null, err := init_or_null(*engine);
    expect(err.kind == .NONE);
    defer close(*engine);
    expect(engine.ptr != null);
    expect(is_null == (backend_id(engine) == .NULL_DRIVER));
} @test
