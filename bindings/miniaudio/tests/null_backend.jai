// Devices on miniaudio's null backend, which keeps a real device's time with no sound card: frames delivered, at the
// rate asked for, in the periods asked for, with silence for input, from miniaudio's own audio thread.
#import "Basic";
#import "Math";
#import "Thread";
#import "Atomics";
#import "Extensions/Testing";
#import "miniaudio";

Counter :: struct {
    frames: s64;            // written by the audio thread, read here atomically
    calls: s64;
    first_call_s: float64 = -1;
    last_call_s: float64;
    nonzero_input: s64;
    input_samples: s64;
    output_samples: s64;
    max_frames: int;
    min_frames := 1 << 30;
    temp_ok := true;
}

count :: (c: *Counter, output: [] $S, input: [] S, frames: int) {
    now := seconds_since_init();
    if c.first_call_s < 0 c.first_call_s = now;
    c.last_call_s = now;
    for input if it != 0 c.nonzero_input += 1;
    c.input_samples += input.count;
    c.output_samples += output.count;
    for * output it.* = 0;
    c.max_frames = max(c.max_frames, frames);
    c.min_frames = min(c.min_frames, frames);
    // The callback's context has temporary storage of its own, reset after each call.
    text := tprint("%", frames);
    if text.count == 0 c.temp_ok = false;
    atomic_add(*c.calls, 1);
    atomic_add(*c.frames, frames);
}

count_float :: (c: *Counter, output: [] float, input: [] float, frames: int) { count(c, output, input, frames); }
count_s16 :: (c: *Counter, output: [] s16, input: [] s16, frames: int) { count(c, output, input, frames); }

run_for :: (device: *Miniaudio_Device, ms: s32) -> Miniaudio_Error {
    error := start(device);
    if error.kind != .NONE return error;
    sleep_milliseconds(ms);
    return stop(device);
}

playback_delivers_frames_at_the_rate_asked :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, sample_rate = 44100, playback_channels = 3, period_frames = 441, periods = 2}, *c, count_float);
    defer close(*device);
    require(device_error.kind == .NONE, error_text(device_error));
    expect_equal(device.backend, Miniaudio_Backend.NULL);
    expect_equal(device.format, Miniaudio_Format.F32);
    expect_equal(device.sample_rate, 44100);
    expect_equal(device.playback_channels, 3);
    expect_equal(device.capture_channels, 0);
    expect_equal(device.period_frames, 441);
    expect_equal(device.periods, 2);
    expect_equal(device.playback_name, "NULL Playback Device");
    expect(!is_started(device));

    require(start(*device).kind == .NONE);
    expect(is_started(device));
    sleep_milliseconds(1000);
    require(stop(*device).kind == .NONE);
    expect(!is_started(device));

    // stop waits for the last call, so nothing more arrives after it.
    frames := atomic_read(*c.frames);
    sleep_milliseconds(100);
    expect_equal(atomic_read(*c.frames), frames);

    // Fixed-size callbacks: every call is one period.
    expect_equal(c.min_frames, 441);
    expect_equal(c.max_frames, 441);
    expect_equal(c.output_samples, frames * 3);
    expect_equal(c.input_samples, 0);
    expect(c.temp_ok);

    // The null device keeps time: between the first call and the last, the frames delivered match the clock, give or
    // take the periods it fills ahead and one period of the timer's granularity.
    elapsed := c.last_call_s - c.first_call_s;
    expect(elapsed > 0.8, tprint("the calls spanned only % s of the 1 s", elapsed));
    delivered_after_first := cast(float64) (frames - 441);
    expected := elapsed * 44100;
    log(t, "% frames in % s: % per second", delivered_after_first, elapsed, delivered_after_first / elapsed);
    expect(abs(delivered_after_first - expected) <= 0.05 * expected + 3 * 441, tprint("% frames over % s, expected about %", delivered_after_first, elapsed, expected));
} @test

capture_gives_silence_in_periods :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE);
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .CAPTURE, sample_rate = 16000, capture_channels = 1, period_frames = 160}, *c, count_s16);
    defer close(*device);
    require(device_error.kind == .NONE, error_text(device_error));
    expect_equal(device.format, Miniaudio_Format.S16);
    expect_equal(device.capture_channels, 1);
    expect_equal(device.capture_name, "NULL Capture Device");
    require(run_for(*device, 300).kind == .NONE);
    expect(c.calls >= 10, tprint("% calls in 300 ms of 10 ms periods", c.calls));
    expect_equal(c.input_samples, c.frames);
    expect_equal(c.output_samples, 0);
    expect_equal(c.nonzero_input, 0);
    expect_equal(c.min_frames, 160);
} @test

duplex_gives_input_and_output_together :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE);
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .DUPLEX, sample_rate = 48000, playback_channels = 2, capture_channels = 1, period_frames = 256}, *c, count_float);
    defer close(*device);
    require(device_error.kind == .NONE, error_text(device_error));
    expect_equal(device.playback_channels, 2);
    expect_equal(device.capture_channels, 1);
    require(run_for(*device, 300).kind == .NONE);
    expect(c.calls > 5);
    expect_equal(c.input_samples, c.frames);
    expect_equal(c.output_samples, c.frames * 2);
    expect_equal(c.nonzero_input, 0);
} @test

// A device on a context of its own, on the first backend that works here. It's never started: these tests don't play
// out loud. On a machine with no working sound that's the null backend; elsewhere a real device, or a clear error.
default_backend_opens_or_fails_clearly :: (t: *Test) {
    c: Counter;
    device, device_error := open_device(.{kind = .PLAYBACK, sample_rate = 48000, playback_channels = 1}, *c, count_float);
    defer close(*device);
    log(t, "default backend: %, %", device.backend, error_text(device_error));
    if device_error.kind == .NONE {
        expect(device.backend != .NONE);
        expect_equal(device.sample_rate, 48000);
        expect(device.playback_name.count > 0);
    } else {
        // Whatever the backend says, as an error with miniaudio's code and text, and no device: WASAPI on a runner
        // with no audio endpoint gives MA_ERROR, "Unknown error".
        expect(device_error.code != 0 && device_error.message.count > 0, error_text(device_error));
        expect(device.handle == null);
    }
} @test

restart_with_null :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, sample_rate = 48000, playback_channels = 1}, *c, count_float);
    defer close(*device);
    require(device_error.kind == .NONE);
    require(run_for(*device, 100).kind == .NONE);
    first := c.frames;
    expect(first > 0);
    require(run_for(*device, 100).kind == .NONE);
    expect(c.frames > first, "no frames after restarting");
} @test

devices_and_formats :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE);
    playback, e1 := playback_devices(*audio);
    defer free_devices(playback);
    capture, e2 := capture_devices(*audio);
    defer free_devices(capture);
    expect(e1.kind == .NONE && e2.kind == .NONE);
    require(playback.count == 1 && capture.count == 1);
    expect_equal(playback[0].name, "NULL Playback Device");
    expect_equal(capture[0].name, "NULL Capture Device");
    expect(playback[0].is_default && capture[0].is_default);

    formats, e3 := native_formats(*audio, .PLAYBACK, *playback[0]);
    defer array_free(formats);
    expect(e3.kind == .NONE, error_text(e3));
    // The null device takes anything: one entry of zeros.
    require(formats.count == 1);
    expect_equal(formats[0].format, Miniaudio_Format.UNKNOWN);
    expect_equal(formats[0].channels, 0);
    expect_equal(formats[0].sample_rate, 0);

    // Opening by id.
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, playback_device = *playback[0]}, *c, count_float);
    defer close(*device);
    expect(device_error.kind == .NONE, error_text(device_error));
    expect_equal(device.playback_name, "NULL Playback Device");
} @test

defaults_fill_in :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    c: Counter;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK}, *c, count_float);
    defer close(*device);
    require(device_error.kind == .NONE);
    // miniaudio's defaults for a device that takes anything: 48 kHz stereo, a 10 ms period at low latency.
    expect_equal(device.sample_rate, 48000);
    expect_equal(device.playback_channels, 2);
    expect_equal(device.period_frames, 480);

    conservative, e := open_device(*audio, .{kind = .PLAYBACK, profile = .CONSERVATIVE}, *c, count_float);
    defer close(*conservative);
    require(e.kind == .NONE);
    expect_equal(conservative.period_frames, 4800);
} @test

errors_and_zero_values :: (t: *Test) {
    zero: Miniaudio_Context;
    c: Counter;
    _, e1 := open_device(*zero, .{}, *c, count_float);
    expect_equal(e1.kind, Miniaudio_Error_Kind.NOT_OPEN);
    _, e2 := playback_devices(*zero);
    expect_equal(e2.kind, Miniaudio_Error_Kind.NOT_OPEN);
    expect_equal(zero.backend, Miniaudio_Backend.NONE);
    close(*zero);
    close(*zero);

    device: Miniaudio_Device;
    expect_equal(start(*device).kind, Miniaudio_Error_Kind.NOT_OPEN);
    expect_equal(stop(*device).kind, Miniaudio_Error_Kind.NOT_OPEN);
    expect(!is_started(device));
    close(*device);
    close(*device);

    _, e3 := open_miniaudio(.NONE);
    expect_equal(e3.kind, Miniaudio_Error_Kind.INVALID_ARGUMENT);

    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    _, e4 := open_device(*audio, .{kind = .LOOPBACK}, *c, count_float);
    expect_equal(e4.kind, Miniaudio_Error_Kind.DEVICE_KIND_NOT_SUPPORTED);
    _, e5 := open_device(*audio, .{kind = cast(Miniaudio_Device_Kind) 9}, *c, count_float);
    expect_equal(e5.kind, Miniaudio_Error_Kind.INVALID_ARGUMENT);
    _, e6 := open_device(*audio, .{playback_channels = 1000}, *c, count_float);
    expect_equal(e6.kind, Miniaudio_Error_Kind.INVALID_ARGUMENT);
    expect(error_text(e6) != "no error");

    // A device closed twice, after being opened and started.
    d, e7 := open_device(*audio, .{}, *c, count_float);
    require(e7.kind == .NONE);
    start(*d);
    close(*d);
    close(*d);
    expect(d.handle == null);
} @test

names_and_version :: (t: *Test) {
    expect_equal(miniaudio_version(), "0.11.26");
    expect_equal(backend_name(.NULL), "Null");
    expect_equal(backend_name(.NULL_LOOPBACK), "Null loopback");
    expect_equal(backend_name(.NONE), "none");
    expect(backend_enabled(.NULL));
    #if OS == .WINDOWS { expect(backend_enabled(.WASAPI)); expect(!backend_enabled(.COREAUDIO)); }
    #if OS == .MACOS   { expect(backend_enabled(.COREAUDIO)); expect(!backend_enabled(.WASAPI)); }
    #if OS == .LINUX   { expect(backend_enabled(.PULSEAUDIO) && backend_enabled(.ALSA) && backend_enabled(.JACK)); expect(!backend_enabled(.WASAPI)); }
} @test
