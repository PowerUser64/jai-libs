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

// How the rate is judged. The null device's clock is absolute: it delivers period k once the clock reaches it, and a
// thread that wakes late delivers everything it owes with no waiting. So a stalled thread (or a runner whose whole VM
// stalled) only ever makes a call late, which can't make the frames look ahead of the clock; and it catches up, so
// a right device gets back to the clock soon after any stall, where one at the wrong rate drifts away for good.
// Comparing the frames with the time at one moment, the last call, can't tell these apart: stop can arrive while the
// device is still catching up, as in CI run 48467070729 on macos-x64, 12% short after a 1 s sleep that took 1.3 s.
// So every call is kept, and judged by two things that a stall can't fake:
// - never ahead of the clock, counted from before start, by more than the tolerance: catches too fast;
// - in the last quarter of the run, back to the clock at least once, within the tolerance: catches too slow. The run
//   goes on past 1 s, up to 10 s, until that happens. A device at the wrong rate never does, and only drifts further.
//   "The clock" here includes the period the device runs ahead of its first call: its first two calls come at once, so
//   a right device is one period ahead of the time since its first call (seen as about 440 frames ahead on every run).
//   Leaving that out would let a device about 5% slow pass about half the time.
Rate_Point :: struct {
    at_s: float64;          // when the call began
    frames_before: s64;     // what the calls before it delivered
}

Rate_Trace :: struct {
    counter: Counter;
    points: [4096] Rate_Point;
    count: s64;             // of points; written by the audio thread, read here atomically
}

trace_float :: (trace: *Rate_Trace, output: [] float, input: [] float, frames: int) {
    if trace.count < trace.points.count {
        trace.points[trace.count] = .{seconds_since_init(), trace.counter.frames};
        atomic_add(*trace.count, 1);
    }
    count(*trace.counter, output, input, frames);
}

// In frames: the furthest ahead of the clock any call was, and the nearest to it that calls in the last quarter of the
// time up to `now_s` got (below 0 if ahead). The quarter is of the time, not of the calls made: after a stall this can
// be looked at before the device has made any call, and its calls from before the stall say nothing about now. Ahead
// counts from `started_s`, before the device started, and behind from the first call, after its clock started, so a
// late start or a stall makes neither look worse than it is. Behind is from where a right device is: `lead` frames,
// the period it runs ahead of its first call, past the clock.
rate_distances :: (points: [] Rate_Point, rate: float64, started_s: float64, now_s: float64, lead: float64) -> ahead: float64, behind: float64 {
    if !points.count return 0, FLOAT64_MAX;
    first := points[0].at_s;
    tail_from := first + 0.75 * (now_s - first);
    ahead := -FLOAT64_MAX;
    behind := FLOAT64_MAX;
    for points {
        ahead = max(ahead, it.frames_before - rate * (it.at_s - started_s)); // no NaN: counts and the clock
        if it.at_s >= tail_from behind = min(behind, rate * (it.at_s - first) + lead - it.frames_before); // no NaN: counts and the clock
    }
    return ahead, behind;
}

playback_delivers_frames_at_the_rate_asked :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    trace: Rate_Trace;
    c := *trace.counter;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, sample_rate = 44100, playback_channels = 3, period_frames = 441, periods = 2}, *trace, trace_float);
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

    // The periods it fills ahead and the timer's granularity.
    TOLERANCE :: 3.0 * 441;
    started_s := seconds_since_init();
    require(start(*device).kind == .NONE);
    expect(is_started(device));
    judged_s: float64;
    last_look_s: float64 = -1;
    while true {
        sleep_milliseconds(50);
        judged_s = seconds_since_init();
        if judged_s - started_s < 1 continue;
        _, behind := rate_distances(array_view(trace.points, 0, atomic_read(*trace.count)), 44100, started_s, judged_s, 441);
        if behind <= TOLERANCE break;
        if judged_s - started_s >= 10 {
            // A stall that ends past the limit is first seen before the device has caught up, which it does at once
            // on waking: so look again for half a second after the limit before giving up. More time only takes a
            // device at the wrong rate further from the clock.
            if last_look_s < 0 last_look_s = judged_s + 0.5;
            else if judged_s >= last_look_s break;
        }
    }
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

    points := array_view(trace.points, 0, atomic_read(*trace.count));
    require(points.count > 1, "the device made no calls");
    expect(points.count < trace.points.count, "more calls than a device at this rate can make in 10 s");
    elapsed := points[points.count - 1].at_s - points[0].at_s;
    if !assert_that(elapsed, greater_than(0.8)) print("the calls spanned only % s of the 1 s\n", elapsed);
    ahead, behind := rate_distances(points, 44100, started_s, judged_s, 441);
    log(t, "% calls over % s: at most % frames ahead of the clock, and within % of it in the last quarter", points.count, elapsed, ahead, behind);
    if !assert_that(ahead, at_most(TOLERANCE)) print("% frames ahead of the clock: too fast\n", ahead);
    if !assert_that(behind, at_most(TOLERANCE)) print("still % frames behind the clock after % s: too slow\n", behind, elapsed);
} @test

// The judgement alone, on runs of known shape, so what it catches doesn't depend on this machine's timing. A run of
// `seconds` at `speed` times the rate asked for, with the thread stalled from `stall_at` for `stall_for`. As the real
// device does, it runs one period ahead: its first two calls come at once.
made_up_run :: (points: *[..] Rate_Point, seconds: float64, speed: float64, stall_at: float64 = -1, stall_for: float64 = 0, stop_in_burst := false) {
    points.count = 0;
    RATE :: 44100.0;
    PERIOD :: 441;
    k := 0;
    while true {
        due := (max(k - 1, 0) * PERIOD) / (RATE * speed);
        at := due;
        if stall_at >= 0 && due >= stall_at at = max(due, stall_at + stall_for); // no NaN: given numbers
        if at > seconds break;
        // A stop arriving in the burst after the stall cuts the run there: the stall's last call is the last.
        if stop_in_burst && stall_at >= 0 && due >= stall_at && due > stall_at + 0.5 * stall_for break;
        array_add(points, .{at, k * PERIOD});
        k += 1;
    }
}

rate_judgement_tells_a_stall_from_a_wrong_rate :: (t: *Test) {
    points: [..] Rate_Point;
    defer array_free(points);
    TOLERANCE :: 3.0 * 441;

    made_up_run(*points, 1, 1);
    ahead, behind := rate_distances(points, 44100, 0, 1, 441);
    if !assert_that(ahead, at_most(TOLERANCE)) || !assert_that(behind, at_most(TOLERANCE)) print("a right device, undisturbed\n");

    // A stall in the middle, then the catching up: the frames are short only for a moment.
    made_up_run(*points, 1, 1, stall_at = 0.5, stall_for = 0.2);
    ahead, behind = rate_distances(points, 44100, 0, 1, 441);
    if !assert_that(ahead, at_most(TOLERANCE)) || !assert_that(behind, at_most(TOLERANCE)) print("a right device, stalled mid-run\n");

    // Stopped in the burst after a stall: behind at that moment, so the test goes on rather than judging here.
    made_up_run(*points, 1.3, 1, stall_at = 0.85, stall_for = 0.45, stop_in_burst = true);
    _, behind = rate_distances(points, 44100, 0, 1.3, 441);
    if !assert_that(behind, greater_than(TOLERANCE)) print("stopped mid-burst, the last quarter never got back to the clock\n");
    // Looked at just after a stall, before the device has run at all: its calls from before the stall don't count.
    made_up_run(*points, 0.85, 1);
    _, behind = rate_distances(points, 44100, 0, 1.3, 441);
    if !assert_that(behind, greater_than(TOLERANCE)) print("no calls since the stall\n");
    // The same device run on past the stall gets back to the clock.
    made_up_run(*points, 2, 1, stall_at = 0.85, stall_for = 0.45);
    _, behind = rate_distances(points, 44100, 0, 2, 441);
    if !assert_that(behind, at_most(TOLERANCE)) print("a right device, run past its stall\n");

    // The wrong rate fails, and neither more time nor a stall rescues it.
    for speed: float64.[0.5, 0.9, 0.95] for seconds: float64.[1, 2, 10] {
        made_up_run(*points, seconds, speed);
        _, behind = rate_distances(points, 44100, 0, seconds, 441);
        if !assert_that(behind, greater_than(TOLERANCE)) print("% times the rate over % s\n", speed, seconds);
        made_up_run(*points, seconds, speed, stall_at = 0.5 * seconds, stall_for = 0.1);
        _, behind = rate_distances(points, 44100, 0, seconds, 441);
        if !assert_that(behind, greater_than(TOLERANCE)) print("% times the rate over % s, stalled\n", speed, seconds);
    }
    for speed: float64.[1.05, 1.1, 2] for seconds: float64.[1, 2, 10] {
        made_up_run(*points, seconds, speed);
        ahead, _ = rate_distances(points, 44100, 0, seconds, 441);
        if !assert_that(ahead, greater_than(TOLERANCE)) print("% times the rate over % s\n", speed, seconds);
        made_up_run(*points, seconds, speed, stall_at = 0.5 * seconds, stall_for = 0.1);
        ahead, _ = rate_distances(points, 44100, 0, seconds, 441);
        if !assert_that(ahead, greater_than(TOLERANCE)) print("% times the rate over % s, stalled\n", speed, seconds);
    }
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

// Each id is one allocation of its own size from the caller's allocator, and free_devices gives every block back by the
// pointer the allocator handed out.
device_lists_are_freed_as_they_were_allocated :: (t: *Test) {
    audio, error := open_miniaudio(.NULL);
    defer close(*audio);
    require(error.kind == .NONE);
    log: Allocation_Log;
    log.inner = context.allocator;
    recorder := Allocator.{record_allocation, *log};
    devices, e := playback_devices(*audio,, recorder);
    require(e.kind == .NONE && devices.count == 1);
    ids := 0;
    for 0..log.count - 1 if log.blocks[it] == devices[0].id {
        ids += 1;
        expect_equal(log.sizes[it], size_of(Miniaudio_Device_Id));
    }
    expect_equal(ids, 1);
    expect_equal(log.count, 3); // the list, the name and the id
    // miniaudio's id for its null device is all zeros, which must have been copied over what the allocator left there.
    nonzero := 0;
    for devices[0].id.bytes if it != 0 nonzero += 1;
    expect_equal(nonzero, 0);
    free_devices(devices,, recorder);
    expect_equal(log.freed, 3);
    expect_equal(log.unknown_frees, 0);
} @test

Allocation_Log :: struct {
    inner: Allocator;
    blocks: [16] *void;
    sizes: [16] s64;
    count: int;
    freed: int;
    unknown_frees: int;
}

record_allocation :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    log := cast(*Allocation_Log) data;
    if mode == .FREE && old_memory {
        known := false;
        for 0..log.count - 1 if log.blocks[it] == old_memory known = true;
        if known log.freed += 1;
        else { log.unknown_frees += 1; return null; }
    }
    result := log.inner.proc(mode, size, old_size, old_memory, log.inner.data);
    if mode == .ALLOCATE && result memset(result, 0xAA, size);
    if mode == .ALLOCATE && log.count < log.blocks.count {
        log.blocks[log.count] = result;
        log.sizes[log.count] = size;
        log.count += 1;
    }
    return result;
}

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
