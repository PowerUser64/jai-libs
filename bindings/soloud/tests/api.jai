// The wrapper's own promises: closing, zero values, conversions, memory and errors. Nothing here needs a device.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "soloud";
C :: #import "soloud/c";

// ---- Closing ----------------------------------------------------------------------------------------------------------

// Each kind must convert to the shared pointer, zero the caller's own variable, and survive being closed again.
closes_twice :: (x: *$T) -> bool {
    close(x);
    if x.ptr != null return false;
    close(x);
    return x.ptr == null;
}

every_kind_of_source_closes_twice :: (t: *Test) {
    wav := make_soloud_wav();
    stream := make_soloud_wav_stream();
    speech := make_soloud_speech();
    sfxr := make_sfxr(.COIN);
    noise := make_soloud_noise();
    monotone := make_monotone();
    ted := make_ted_sid();
    vic := make_vic();
    vizsn := make_vizsn();
    bus := make_soloud_bus();
    queue := make_soloud_queue();
    expect(closes_twice(*wav));
    expect(closes_twice(*stream));
    expect(closes_twice(*speech));
    expect(closes_twice(*sfxr));
    expect(closes_twice(*noise));
    expect(closes_twice(*monotone));
    expect(closes_twice(*ted));
    expect(closes_twice(*vic));
    expect(closes_twice(*vizsn));
    expect(closes_twice(*bus));
    expect(closes_twice(*queue));
} @test

every_kind_of_filter_closes_twice :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);

    biquad := make_biquad_filter(.LOWPASS, 500);
    echo := make_echo_filter(0.1);
    lofi := make_lofi_filter(8000, 4);
    flanger := make_flanger_filter();
    freeverb := make_freeverb_filter();
    bass := make_bassboost_filter();
    robot := make_robotize_filter();
    shaper := make_waveshaper_filter();
    dc := make_dc_removal_filter();
    fft := make_fft_filter();
    duck := make_duck_filter(engine, .{});
    eq := make_eq_filter();
    expect(closes_twice(*biquad));
    expect(closes_twice(*echo));
    expect(closes_twice(*lofi));
    expect(closes_twice(*flanger));
    expect(closes_twice(*freeverb));
    expect(closes_twice(*bass));
    expect(closes_twice(*robot));
    expect(closes_twice(*shaper));
    expect(closes_twice(*dc));
    expect(closes_twice(*fft));
    expect(closes_twice(*duck));
    expect(closes_twice(*eq));
} @test

closing_through_the_shared_pointer_zeroes_the_original :: (t: *Test) {
    wav := make_soloud_wav();
    source: *Audio_Source = *wav;
    close(source);
    expect(wav.ptr == null);
    close(*wav);

    echo := make_echo_filter(0.1);
    filter: *Soloud_Filter = *echo;
    close(filter);
    expect(echo.ptr == null);
    close(*echo);
} @test

zero_handles_close_quietly :: (t: *Test) {
    engine: Soloud;
    source: Audio_Source;
    filter: Soloud_Filter;
    group: Voice_Group;
    wav: Soloud_Wav;
    close(*engine);
    close(*source);
    close(*filter);
    close(*group);
    close(*wav);
} @test

the_engine_closes_twice_and_after_failing :: (t: *Test) {
    engine: Soloud;
    expect(init(*engine, .NULL_DRIVER).kind == .NONE);
    expect(engine.ptr != null);
    close(*engine);
    expect(engine.ptr == null);
    close(*engine);

    expect(init(*engine, .NULL_DRIVER, channels = 3).kind == .INVALID_PARAMETER);
    close(*engine);
    close(*engine);
} @test

init_closes_what_was_there :: (t: *Test) {
    engine: Soloud;
    expect(init(*engine, .NULL_DRIVER, sample_rate = 8000).kind == .NONE);
    expect(init(*engine, .NULL_DRIVER, sample_rate = 16000).kind == .NONE);
    defer close(*engine);
    expect(backend_sample_rate(engine) == 16000);
} @test

closing_a_source_stops_its_voices :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    samples: [1000] float32;
    wav := wav_from_samples(samples);
    set_looping(wav);
    voice := play(engine, wav);
    expect(is_valid(voice));
    close(*wav);
    expect(!is_valid(voice));
    close(*wav);
} @test

voice_groups_close_twice :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    samples: [1000] float32;
    wav := wav_from_samples(samples);
    defer close(*wav);
    set_looping(wav);

    group := make_voice_group(engine);
    expect(group.handle != 0);
    voice := play(engine, wav);
    expect(add(group, voice).kind == .NONE);

    owner, handle := group.engine, group.handle;
    close(*group);
    expect(group.engine == null && group.handle == 0);
    expect(C.Soloud_isVoiceGroup(owner, handle) == 0);
    close(*group);

    // Its voices go on.
    expect(is_valid(voice));
} @test

// ---- Zero values ------------------------------------------------------------------------------------------------------

the_zero_voice_does_nothing :: (t: *Test) {
    voice: Voice;
    expect(!is_valid(voice));
    stop(voice);
    set_volume(voice, 1);
    set_pan(voice, 1);
    set_pan_absolute(voice, 1, 1);
    set_channel_volume(voice, 0, 1);
    set_sample_rate(voice, 1000);
    set_pause(voice);
    set_protect(voice);
    set_looping(voice);
    set_auto_stop(voice);
    set_loop_point(voice, 1);
    set_inaudible_behavior(voice, true, true);
    set_delay_samples(voice, 1);
    fade_volume(voice, 0, 1);
    fade_pan(voice, 0, 1);
    fade_relative_play_speed(voice, 1, 1);
    oscillate_volume(voice, 0, 1, 1);
    oscillate_pan(voice, 0, 1, 1);
    oscillate_relative_play_speed(voice, 1, 2, 1);
    schedule_stop(voice, 1);
    schedule_pause(voice, 1);
    set_3d_source(voice, .{});
    set_3d_source_position(voice, .{});
    set_3d_source_velocity(voice, .{});
    set_3d_min_max_distance(voice, 1, 2);
    set_3d_attenuation(voice, .INVERSE, 1);
    set_3d_doppler_factor(voice, 1);
    set_filter_parameter(voice, 0, Biquad_Param.WET, 1);
    fade_filter_parameter(voice, 0, 0, 1, 1);
    oscillate_filter_parameter(voice, 0, 0, 0, 1, 1);

    expect(get_volume(voice) == 0);
    expect(overall_volume(voice) == 0);
    expect(get_pan(voice) == 0);
    expect(get_relative_play_speed(voice) == 0);
    expect(get_sample_rate(voice) == 0);
    expect(!get_pause(voice));
    expect(!get_protect(voice));
    expect(!get_looping(voice));
    expect(!get_auto_stop(voice));
    expect(get_loop_point(voice) == 0);
    expect(loop_count(voice) == 0);
    expect(stream_time(voice) == 0);
    expect(stream_position(voice) == 0);
    expect(info(voice, 0) == 0);
    expect(get_filter_parameter(voice, 0, 0) == 0);

    expect(seek(voice, 1).kind == .INVALID_PARAMETER);
    expect(set_relative_play_speed(voice, 1).kind == .INVALID_PARAMETER);
} @test

a_sound_on_a_bus_that_isnt_playing_gives_a_usable_voice :: (t: *Test) {
    samples: [1000] float32;
    wav := wav_from_samples(samples);
    defer close(*wav);
    bus := make_soloud_bus();
    defer close(*bus);

    voice := play(bus, wav);
    expect(!is_valid(voice));
    set_volume(voice, 1);
    stop(voice);
    expect(get_volume(voice) == 0);
} @test

a_zero_group_acts_as_empty :: (t: *Test) {
    group: Voice_Group;
    expect(is_empty(group));
    stop(group);
    set_volume(group, 1);
    expect(add(group, .{}).kind == .INVALID_PARAMETER);
} @test

assertions: int;

last_assertion: string;

capture :: (location: Source_Code_Location, message: string) -> bool {
    assertions += 1;
    last_assertion = copy_temporary_string(message);
    return false;
}

// The call must assert, once, naming itself, and then not go on into C.
expect_refused :: (name: string, call: Code, loc := #caller_location, caller := #scope_caller) #expand {
    before := assertions;
    push_context {
        context.assertion_failed = capture;
        #insert call;
    }
    if assertions != before + 1 || !contains(last_assertion, tprint("soloud.%:", name)) {
        fail(caller.t, tprint("% should assert: % assertions, last \"%\"", name, assertions - before, last_assertion), loc);
    }
}

a_zero_engine_asserts_instead_of_crashing :: (t: *Test) {
    engine: Soloud;
    samples: [1000] float32;
    wav := wav_from_samples(samples);
    defer close(*wav);
    buffer: [16] float32;
    ints: [16] s16;

    expect_refused("backend_id", #code {
        backend_id(engine);
    });
    expect_refused("backend_name", #code {
        backend_name(engine);
    });
    expect_refused("backend_channels", #code {
        backend_channels(engine);
    });
    expect_refused("backend_sample_rate", #code {
        backend_sample_rate(engine);
    });
    expect_refused("backend_buffer_size", #code {
        backend_buffer_size(engine);
    });
    expect_refused("set_global_volume", #code {
        set_global_volume(engine, 1);
    });
    expect_refused("get_global_volume", #code {
        get_global_volume(engine);
    });
    expect_refused("fade_global_volume", #code {
        fade_global_volume(engine, 0, 1);
    });
    expect_refused("oscillate_global_volume", #code {
        oscillate_global_volume(engine, 0, 1, 1);
    });
    expect_refused("set_post_clip_scaler", #code {
        set_post_clip_scaler(engine, 1);
    });
    expect_refused("get_post_clip_scaler", #code {
        get_post_clip_scaler(engine);
    });
    expect_refused("set_main_resampler", #code {
        set_main_resampler(engine, .LINEAR);
    });
    expect_refused("get_main_resampler", #code {
        get_main_resampler(engine);
    });
    expect_refused("stop_all", #code {
        stop_all(engine);
    });
    expect_refused("pause_all", #code {
        pause_all(engine);
    });
    expect_refused("voice_count", #code {
        voice_count(engine);
    });
    expect_refused("active_voice_count", #code {
        active_voice_count(engine);
    });
    expect_refused("max_active_voice_count", #code {
        max_active_voice_count(engine);
    });
    expect_refused("count_voices", #code {
        count_voices(engine, wav);
    });
    expect_refused("set_visualization", #code {
        set_visualization(engine);
    });
    expect_refused("calc_fft", #code {
        calc_fft(engine);
    });
    expect_refused("wave_data", #code {
        wave_data(engine);
    });
    expect_refused("approximate_volume", #code {
        approximate_volume(engine, 0);
    });
    expect_refused("mix", #code {
        mix(engine, buffer);
    });
    expect_refused("mix", #code {
        mix(engine, ints);
    });
    expect_refused("render", #code {
        render(engine, 1);
    });
    expect_refused("render_until_finished", #code {
        render_until_finished(engine, 1);
    });
    expect_refused("play", #code {
        play(engine, wav);
    });
    expect_refused("play_clocked", #code {
        play_clocked(engine, 0, wav);
    });
    expect_refused("play_background", #code {
        play_background(engine, wav);
    });
    expect_refused("play_3d", #code {
        play_3d(engine, wav, .{});
    });
    expect_refused("play_3d_clocked", #code {
        play_3d_clocked(engine, 0, wav, .{});
    });
    expect_refused("make_voice_group", #code {
        make_voice_group(engine);
    });
    expect_refused("update_3d_audio", #code {
        update_3d_audio(engine);
    });
    expect_refused("get_3d_sound_speed", #code {
        get_3d_sound_speed(engine);
    });
    expect_refused("set_3d_listener", #code {
        set_3d_listener(engine, .{}, .{}, .{});
    });
    expect_refused("set_3d_listener_position", #code {
        set_3d_listener_position(engine, .{});
    });
    expect_refused("set_3d_listener_at", #code {
        set_3d_listener_at(engine, .{});
    });
    expect_refused("set_3d_listener_up", #code {
        set_3d_listener_up(engine, .{});
    });
    expect_refused("set_3d_listener_velocity", #code {
        set_3d_listener_velocity(engine, .{});
    });
    expect_refused("clear_global_filter", #code {
        clear_global_filter(engine, 0);
    });
    expect_refused("set_filter_parameter", #code {
        set_filter_parameter(engine, 0, Biquad_Param.WET, 1);
    });
    expect_refused("get_filter_parameter", #code {
        get_filter_parameter(engine, 0, 0);
    });
    expect_refused("fade_filter_parameter", #code {
        fade_filter_parameter(engine, 0, 0, 1, 1);
    });
    expect_refused("oscillate_filter_parameter", #code {
        oscillate_filter_parameter(engine, 0, 0, 0, 1, 1);
    });

    expect(set_max_active_voice_count(engine, 1).kind == .INVALID_PARAMETER);
    expect(set_speaker_position(engine, 0, .{}).kind == .INVALID_PARAMETER);
    _, position_error := get_speaker_position(engine, 0);
    expect(position_error.kind == .INVALID_PARAMETER);
    expect(set_3d_sound_speed(engine, 1).kind == .INVALID_PARAMETER);
    duck, duck_error := make_duck_filter(engine, .{});
    defer close(*duck);
    expect(duck_error.kind == .INVALID_PARAMETER);
} @test

a_closed_engine_asserts_too :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    close(*engine);
    expect_refused("voice_count", #code {
        voice_count(engine);
    });
} @test

zero_sources_assert_instead_of_crashing :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    source: Audio_Source;
    wav: Soloud_Wav;
    stream: Soloud_Wav_Stream;
    sfxr: Sfxr;
    noise: Soloud_Noise;
    vic: Vic;
    vizsn: Vizsn;
    bus: Soloud_Bus;
    queue: Soloud_Queue;
    echo := make_echo_filter(0.1);
    defer close(*echo);
    good := make_soloud_wav();
    defer close(*good);
    octaves: [10] float32;

    expect_refused("count_voices", #code {
        count_voices(engine, source);
    });
    expect_refused("set_volume", #code {
        set_volume(source, 1);
    });
    expect_refused("set_looping", #code {
        set_looping(source);
    });
    expect_refused("set_auto_stop", #code {
        set_auto_stop(source);
    });
    expect_refused("set_loop_point", #code {
        set_loop_point(source, 1);
    });
    expect_refused("get_loop_point", #code {
        get_loop_point(source);
    });
    expect_refused("set_inaudible_behavior", #code {
        set_inaudible_behavior(source, true, true);
    });
    expect_refused("set_3d_min_max_distance", #code {
        set_3d_min_max_distance(source, 1, 2);
    });
    expect_refused("set_3d_attenuation", #code {
        set_3d_attenuation(source, .INVERSE, 1);
    });
    expect_refused("set_3d_doppler_factor", #code {
        set_3d_doppler_factor(source, 1);
    });
    expect_refused("set_3d_listener_relative", #code {
        set_3d_listener_relative(source);
    });
    expect_refused("set_3d_distance_delay", #code {
        set_3d_distance_delay(source);
    });
    expect_refused("stop", #code {
        stop(source);
    });
    expect_refused("set_filter", #code {
        set_filter(source, 0, echo);
    });
    expect_refused("clear_filter", #code {
        clear_filter(source, 0);
    });
    expect_refused("length", #code {
        length(wav);
    });
    expect_refused("length", #code {
        length(stream);
    });
    expect_refused("reset_params", #code {
        reset_params(sfxr);
    });
    expect_refused("set_type", #code {
        set_type(noise, .PINK);
    });
    expect_refused("set_octave_scale", #code {
        set_octave_scale(noise, octaves);
    });
    expect_refused("set_model", #code {
        set_model(vic, .NTSC);
    });
    expect_refused("get_model", #code {
        get_model(vic);
    });
    expect_refused("set_register", #code {
        set_register(vic, .ALTO, 1);
    });
    expect_refused("get_register", #code {
        get_register(vic, .ALTO);
    });
    expect_refused("set_text", #code {
        set_text(vizsn, "x");
    });
    expect_refused("set_visualization", #code {
        set_visualization(bus);
    });
    expect_refused("calc_fft", #code {
        calc_fft(bus);
    });
    expect_refused("wave_data", #code {
        wave_data(bus);
    });
    expect_refused("approximate_volume", #code {
        approximate_volume(bus, 0);
    });
    expect_refused("active_voice_count", #code {
        active_voice_count(bus);
    });
    expect_refused("set_resampler", #code {
        set_resampler(bus, .LINEAR);
    });
    expect_refused("get_resampler", #code {
        get_resampler(bus);
    });
    expect_refused("annex", #code {
        annex(bus, .{});
    });
    expect_refused("queue_count", #code {
        queue_count(queue);
    });

    // On each side of a call that takes two.
    expect_refused("play", #code {
        play(engine, source);
    });
    expect_refused("play_clocked", #code {
        play_clocked(engine, 0, source);
    });
    expect_refused("play_background", #code {
        play_background(engine, source);
    });
    expect_refused("play_3d", #code {
        play_3d(engine, source, .{});
    });
    expect_refused("play_3d_clocked", #code {
        play_3d_clocked(engine, 0, source, .{});
    });
    expect_refused("play", #code {
        play(bus, good);
    });
    expect_refused("play_clocked", #code {
        play_clocked(bus, 0, good);
    });
    expect_refused("play_3d", #code {
        play_3d(bus, good, .{});
    });
    expect_refused("play_3d_clocked", #code {
        play_3d_clocked(bus, 0, good, .{});
    });
    expect_refused("is_playing", #code {
        is_playing(queue, good);
    });

    live_bus := make_soloud_bus();
    defer close(*live_bus);
    expect_refused("play", #code {
        play(live_bus, source);
    });
    expect_refused("play_clocked", #code {
        play_clocked(live_bus, 0, source);
    });
    expect_refused("play_3d", #code {
        play_3d(live_bus, source, .{});
    });
    expect_refused("play_3d_clocked", #code {
        play_3d_clocked(live_bus, 0, source, .{});
    });

    live_queue := make_soloud_queue();
    defer close(*live_queue);
    expect_refused("is_playing", #code {
        is_playing(live_queue, source);
    });
    expect(play(live_queue, source).kind == .INVALID_PARAMETER);
    expect(set_params_from(live_queue, source).kind == .INVALID_PARAMETER);
} @test

zero_sources_return_errors_where_they_can :: (t: *Test) {
    wav: Soloud_Wav;
    stream: Soloud_Wav_Stream;
    speech: Soloud_Speech;
    sfxr: Sfxr;
    monotone: Monotone;
    ted: Ted_Sid;
    bus: Soloud_Bus;
    queue: Soloud_Queue;
    good := make_soloud_wav();
    defer close(*good);
    bytes: [4] u8;
    floats: [4] float32;
    ints: [4] s16;

    says_not_open :: (error: Soloud_Error, call: string, loc := #caller_location, caller := #scope_caller) #expand {
        if error.kind != .INVALID_PARAMETER || !contains(error.message, tprint("soloud.%:", call)) || !contains(error.message, "isn't open") {
            fail(caller.t, tprint("wanted % to say it isn't open, got %", call, error), loc);
        }
    }
    says_not_open(load(wav, "x"), "load");
    says_not_open(load(wav, bytes), "load");
    says_not_open(set_samples(wav, floats), "set_samples");
    says_not_open(set_samples(wav, ints), "set_samples");
    says_not_open(set_samples(wav, bytes), "set_samples");
    says_not_open(load(stream, "x"), "load");
    says_not_open(load(stream, bytes), "load");
    says_not_open(load_to_memory(stream, "x"), "load_to_memory");
    says_not_open(set_text(speech, "x"), "set_text");
    says_not_open(set_params(speech), "set_params");
    says_not_open(load_preset(sfxr, .COIN), "load_preset");
    says_not_open(load_params(sfxr, "x"), "load_params");
    says_not_open(load_params(sfxr, bytes), "load_params");
    says_not_open(load(monotone, "x"), "load");
    says_not_open(load(monotone, bytes), "load");
    says_not_open(set_params(monotone, 1), "set_params");
    says_not_open(load(ted, "x"), "load");
    says_not_open(load(ted, bytes), "load");
    says_not_open(set_channels(bus, 2), "set_channels");
    says_not_open(play(queue, good), "play");
    says_not_open(set_params_from(queue, good), "set_params_from");
} @test

zero_filters_assert_instead_of_crashing :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    filter: Soloud_Filter;
    wav := make_soloud_wav();
    defer close(*wav);

    expect_refused("filter_param_count", #code {
        filter_param_count(filter);
    });
    expect_refused("filter_param_name", #code {
        filter_param_name(filter, 0);
    });
    expect_refused("filter_param_type", #code {
        filter_param_type(filter, 0);
    });
    expect_refused("filter_param_max", #code {
        filter_param_max(filter, 0);
    });
    expect_refused("filter_param_min", #code {
        filter_param_min(filter, 0);
    });

    // A zero filter here used to empty the slot, with no word that the filter was missing.
    expect_refused("set_filter", #code {
        set_filter(wav, 0, filter);
    });
    expect_refused("set_global_filter", #code {
        set_global_filter(engine, 0, filter);
    });

    eq: Eq_Filter;
    expect(set_band(eq, 1, 1).kind == .INVALID_PARAMETER);
} @test

// ---- Conversions ------------------------------------------------------------------------------------------------------

plain_ints_pass_straight_through :: (t: *Test) {
    rate := 48000;
    channels := 1;
    block := 1024;
    engine: Soloud;
    expect(init(*engine, .NULL_DRIVER, sample_rate = rate, buffer_size = block, channels = channels).kind == .NONE);
    defer close(*engine);
    expect_equal(backend_sample_rate(engine), rate);
    expect_equal(backend_channels(engine), channels);
    expect_equal(backend_buffer_size(engine), block);

    samples: [4800] float32;
    wav, wav_error := wav_from_samples(samples, rate, channels);
    defer close(*wav);
    expect(wav_error.kind == .NONE);
    assert_that(abs(length(wav) - 0.1), less_than(0.0001));

    slot := 0;
    echo := make_echo_filter(0.01);
    defer close(*echo);
    set_filter(wav, slot, echo);

    voice := play(engine, wav);
    expect_equal(voice_count(engine), 1);
    expect_equal(count_voices(engine, wav), 1);
    delay := 100;
    set_delay_samples(voice, delay);
    set_channel_volume(voice, slot, 1);

    parameter := 0;
    set_filter_parameter(voice, slot, parameter, 0.5);
    expect(get_filter_parameter(voice, slot, parameter) == 0.5);
    expect(get_filter_parameter(voice, slot, Echo_Param.WET) == 0.5);
    stop(voice);
    clear_filter(wav, slot);
} @test

numbers_out_of_range_are_refused_not_wrapped :: (t: *Test) {
    samples: [100] float32;
    wav := make_soloud_wav();
    defer close(*wav);

    engine: Soloud;
    expect(init(*engine, .NULL_DRIVER, channels = -1).kind == .INVALID_PARAMETER);
    expect(engine.ptr == null);
    expect(init(*engine, .NULL_DRIVER, channels = (1 << 32) + 2).kind == .INVALID_PARAMETER);
    expect(init(*engine, .NULL_DRIVER, sample_rate = -1).kind == .INVALID_PARAMETER);
    expect(init(*engine, .NULL_DRIVER, buffer_size = -1).kind == .INVALID_PARAMETER);
    expect(engine.ptr == null);

    expect(set_samples(wav, samples, sample_rate = 0).kind == .INVALID_PARAMETER);
    expect(set_samples(wav, samples, sample_rate = -44100).kind == .INVALID_PARAMETER);
    expect(set_samples(wav, samples, channels = -1).kind == .INVALID_PARAMETER);
    expect(set_samples(wav, samples, channels = 9).kind == .INVALID_PARAMETER);
    expect(set_samples(wav, samples, channels = (1 << 32) + 1).kind == .INVALID_PARAMETER);
    expect(set_samples(wav, samples, channels = 8).kind == .NONE);

    queue, queue_error := make_soloud_queue(0, 2);
    defer close(*queue);
    expect(queue_error.kind == .INVALID_PARAMETER);
    bus := make_soloud_bus();
    defer close(*bus);
    expect(set_channels(bus, -1).kind == .INVALID_PARAMETER);

    eq := make_eq_filter();
    defer close(*eq);
    expect(set_band(eq, -1, 1).kind == .INVALID_PARAMETER);

    monotone := make_monotone();
    defer close(*monotone);
    expect(set_params(monotone, -1).kind == .INVALID_PARAMETER);
    expect(set_params(monotone, 1 << 32).kind == .INVALID_PARAMETER);

    // A slot, channel or parameter that doesn't exist does nothing, as it does in SoLoud.
    expect(init(*engine, .NULL_DRIVER).kind == .NONE);
    defer close(*engine);
    echo := make_echo_filter(0.01);
    defer close(*echo);
    set_filter(wav, -1, echo);
    set_filter(wav, 1 << 40, echo);
    clear_filter(wav, -1);
    set_global_filter(engine, -1, echo);
    expect(set_speaker_position(engine, -1, .{}).kind == .INVALID_PARAMETER);
    expect(approximate_volume(engine, -1) == 0);
    expect(set_max_active_voice_count(engine, -1).kind == .INVALID_PARAMETER);

    expect(set_samples(wav, samples).kind == .NONE);
    voice := play(engine, wav);
    set_filter_parameter(voice, -1, -1, 1);
    set_channel_volume(voice, -1, 1);
    set_delay_samples(voice, -1);
    expect(is_valid(voice));

    // An unknown filter parameter's name is empty, not a crash.
    expect_equal(filter_param_name(echo, 99), "");
    expect_equal(filter_param_name(echo, -1), "");
} @test

// ---- Memory -----------------------------------------------------------------------------------------------------------

rendering_with_no_time_gives_nothing :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);

    nan: float64 = 0;
    nan /= nan;
    for seconds: float64.[0, -1, nan] {
        a := render(engine, seconds);
        expect_equal(a.count, 0);
        b := render_until_finished(engine, seconds);
        expect_equal(b.count, 0);
    }
} @test

rendering_comes_from_the_context_allocator :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    samples: [4410] float32;
    wav := wav_from_samples(samples);
    defer close(*wav);

    // The test framework fails a test on anything from its allocator that isn't freed, so here nothing may come from it.
    play(engine, wav);
    a := render(engine, 0.01,, temp);
    expect(a.count > 0);
    b := render_until_finished(engine, 1,, temp);
    expect(b.count > 0);

    // And this must, and must be freed under it.
    pool: Pool_Counter;
    allocator := Allocator.{ count_allocations, *pool };
    play(engine, wav);
    c := render(engine, 0.01,, allocator);
    expect(pool.live == 1);
    array_free(c,, allocator);
    d := render_until_finished(engine, 1,, allocator);
    expect(pool.live >= 1);
    array_free(d,, allocator);
    expect(pool.live == 0);
} @test

Pool_Counter :: struct {
    live: int;
}

count_allocations :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    pool := cast(*Pool_Counter) data;
    if mode == .ALLOCATE || (mode == .RESIZE && !old_memory) pool.live += 1;
    if mode == .FREE pool.live -= 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}

#if OS == .LINUX {
    // The test framework sees what goes through context.allocator. This is for C's: malloc's own count of what's in use,
    // over repeated rounds of everything close has to free, so that a leak can't hide behind a one-time allocation.
    Mallinfo :: struct {
        arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost: s32;
    }

    libc :: #system_library "libc";
    mallinfo :: () -> Mallinfo #c_call #foreign libc;

    close_frees_what_c_allocated :: (t: *Test) {
        round :: () {
            engine: Soloud;
            init(*engine, .NULL_DRIVER);
            defer close(*engine);
            samples: [1000] float32;
            wav := wav_from_samples(samples);
            defer close(*wav);
            speech := make_soloud_speech("Hello");
            defer close(*speech);
            bus := make_soloud_bus();
            defer close(*bus);
            queue := make_soloud_queue();
            defer close(*queue);
            echo := make_echo_filter(0.01);
            defer close(*echo);
            set_filter(wav, 0, echo);
            group := make_voice_group(engine);
            defer close(*group);
            play(engine, wav);
            play(engine, speech);
            play(engine, bus);
            out := render(engine, 0.05);
            array_free(out);
            stop_all(engine);
        }

        // A few to settle whatever is kept for good, such as the C library's own tables.
        for 1..3 round();
        reset_temporary_storage();
        before := mallinfo().uordblks;
        for 1..30 {
            round();
            reset_temporary_storage();
        }
        growth := mallinfo().uordblks - before;
        expect(growth < 4096, tprint("malloc grew by % bytes over 30 rounds", growth));
    } @test
}

// ---- Errors -----------------------------------------------------------------------------------------------------------

error_text_is_one_line :: (t: *Test) {
    expect_equal(error_text(.{}), "no error");

    wav, error := load_wav("/no/such/file.wav");
    defer close(*wav);
    expect_equal(error_text(error), "FILE_NOT_FOUND: File not found");
    expect_equal(error.code, 2);

    _, bad := make_soloud_queue(0);
    expect(contains(error_text(bad), "INVALID_PARAMETER: soloud.make_soloud_queue"));
} @test

// ---- The raw API ------------------------------------------------------------------------------------------------------

the_raw_api_takes_the_wrappers_handles :: (t: *Test) {
    engine: Soloud;
    init(*engine, .NULL_DRIVER);
    defer close(*engine);
    samples: [1000] float32;
    wav := wav_from_samples(samples);
    defer close(*wav);
    voice := play(engine, wav);
    expect_equal(C.Soloud_getVoiceCount(engine.ptr), 1);
    expect_equal(C.Soloud_countAudioSource(engine.ptr, wav.ptr), 1);
    expect(C.Soloud_isValidVoiceHandle(voice.engine, voice.handle) != 0);
} @test
