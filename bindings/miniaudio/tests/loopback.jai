// The whole duplex path, end to end, with no sound card: on the null loopback backend, what the callback plays comes
// back as its input a fixed number of frames later, through miniaudio's audio thread, buffering and conversion. A ramp
// of exact values (multiples of 1/4096, which every format here holds exactly) must come back sample for sample.
#import "Basic";
#import "Extensions/Testing";
#import "testkit";
#import "miniaudio";

FRAMES_KEPT :: 16384;

Echo :: struct($S: Type) {
    played: int;            // frames written so far
    heard: [FRAMES_KEPT * 4] S;     // up to four channels
    heard_frames: int;
    channels: int;
}

// Channel 0 plays frame n as (n % 2048 + 1) / 4096; channel 1, if there is one, plays its negative.
ramp_value :: (n: int, channel: int) -> float {
    v := cast(float) (n % 2048 + 1) / 4096.0;
    return ifx channel == 0 then v else -v;
}

to_sample :: ($S: Type, x: float) -> S {
    #if S == float return x;
    else #if S == s16 return cast(s16) (x * 32768);
    else #if S == s32 return cast(s32) (x * 2147483648.0);
    else #assert(false);
}

echo :: (e: *Echo($S), output: [] S, input: [] S, frames: int) {
    for f: 0..frames - 1 {
        for ch: 0..e.channels - 1 output[f * e.channels + ch] = to_sample(S, ramp_value(e.played + f, ch));
        if e.heard_frames < FRAMES_KEPT {
            for ch: 0..e.channels - 1 e.heard[e.heard_frames * e.channels + ch] = input[f * e.channels + ch];
            e.heard_frames += 1;
        }
    }
    e.played += frames;
}

// Runs a duplex loopback device until FRAMES_KEPT frames have come back, and checks them against the ramp.
check_loopback :: (t: *Test, $S: Type, channels: int, period: int, clip := false) -> latency: int {
    audio, error := open_miniaudio(.NULL_LOOPBACK);
    defer close(*audio);
    if !expect(error.kind == .NONE, error_text(error)) return -1;
    expect_equal(audio.backend, Miniaudio_Backend.NULL_LOOPBACK);
    callback :: (e: *Echo(S), output: [] S, input: [] S, frames: int) { echo(e, output, input, frames); }
    e := New(Echo(S));
    defer free(e);
    e.channels = channels;
    device, device_error := open_device(*audio, .{kind = .DUPLEX, sample_rate = 48000, playback_channels = channels, capture_channels = channels, period_frames = period, clip = clip}, e, callback);
    defer close(*device);
    if !expect(device_error.kind == .NONE, error_text(device_error)) return -1;
    expect_equal(device.backend, Miniaudio_Backend.NULL_LOOPBACK);
    expect(start(*device).kind == .NONE);
    for 1..400 { if e.heard_frames >= FRAMES_KEPT break; sleep_milliseconds(10); }
    stop(*device);
    if !expect_equal(e.heard_frames, FRAMES_KEPT, "not everything came back in 4 s") return -1;

    // Silence until the latency, then the ramp, every frame of it, on every channel.
    latency := -1;
    for f: 0..FRAMES_KEPT - 1 if e.heard[f * channels] != 0 { latency = f; break; }
    if !expect(latency > 0, "nothing came back") return -1;
    wrong := 0;
    first_wrong := -1;
    for f: latency..FRAMES_KEPT - 1 for ch: 0..channels - 1 {
        if e.heard[f * channels + ch] != to_sample(S, ramp_value(f - latency, ch)) {
            if first_wrong < 0 first_wrong = f;
            wrong += 1;
        }
    }
    expect_equal(wrong, 0, tprint("frame % came back wrong first, after a latency of %", first_wrong, latency));
    return latency;
}

float_stereo_comes_back_exactly :: (t: *Test) {
    latency := check_loopback(t, float, 2, 256);
    log(t, "latency % frames", latency);
    // Two periods: one read before the first write, and one in miniaudio's fixed-size callback buffer.
    expect_equal(latency, 512);
} @test

s16_mono_comes_back_exactly :: (t: *Test) {
    expect_equal(check_loopback(t, s16, 1, 480), 960);
} @test

s32_four_channels_comes_back_exactly :: (t: *Test) {
    expect_equal(check_loopback(t, s32, 4, 128), 256);
} @test

clipping_applies_to_float_output :: (t: *Test) {
    Loud :: struct { heard_max: float; heard: int; }
    loud :: (l: *Loud, output: [] float, input: [] float, frames: int) {
        for * output it.* = 3;
        for input { l.heard_max = max_or_nan(l.heard_max, it); }
        l.heard += frames;
    }
    for clip: bool.[true, false] {
        audio, error := open_miniaudio(.NULL_LOOPBACK);
        defer close(*audio);
        l: Loud;
        device, device_error := open_device(*audio, .{kind = .DUPLEX, sample_rate = 48000, playback_channels = 1, capture_channels = 1, period_frames = 256, clip = clip}, *l, loud);
        defer close(*device);
        require(device_error.kind == .NONE, error_text(device_error));
        start(*device);
        for 1..300 { if l.heard > 4096 break; sleep_milliseconds(10); }
        stop(*device);
        expect_equal(l.heard_max, ifx clip then 1.0 else 3.0);
    }
} @test

echo_float :: (e: *Echo(float), output: [] float, input: [] float, frames: int) { echo(e, output, input, frames); }

only_duplex_and_one_at_a_time :: (t: *Test) {
    audio, error := open_miniaudio(.NULL_LOOPBACK);
    defer close(*audio);
    require(error.kind == .NONE);
    e: Echo(float);
    e.channels = 1;
    _, playback_error := open_device(*audio, .{kind = .PLAYBACK}, *e, echo_float);
    expect_equal(playback_error.kind, Miniaudio_Error_Kind.DEVICE_KIND_NOT_SUPPORTED);
    first, first_error := open_device(*audio, .{kind = .DUPLEX, playback_channels = 1, capture_channels = 1}, *e, echo_float);
    require(first_error.kind == .NONE);
    second, second_error := open_device(*audio, .{kind = .DUPLEX, playback_channels = 1, capture_channels = 1}, *e, echo_float);
    expect_equal(second_error.kind, Miniaudio_Error_Kind.DEVICE_IN_USE);
    close(*second);
    close(*first);
    // Free again once the first is closed.
    third, third_error := open_device(*audio, .{kind = .DUPLEX, playback_channels = 1, capture_channels = 1}, *e, echo_float);
    expect(third_error.kind == .NONE, error_text(third_error));
    close(*third);
} @test
