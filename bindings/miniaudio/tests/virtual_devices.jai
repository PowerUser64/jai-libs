// Real backends with virtual devices, on Linux: PulseAudio's, against a server without hardware, and ALSA's, against a file. What's
// played has to come back with the right pitch and level, through miniaudio, the system's client library and the server.
//
// Skipped unless tests/virtual/run.sh started this, which makes the server and the devices, and sets MINIAUDIO_VIRTUAL. CI does that.
// Before anything else, each test proves that it talks to that server and to no other, such as the one of a desktop: see `open_pulse`. Without the
// proof it fails, and has opened nothing and changed nothing.
#import "Basic";
#import "File";
#import "Math";
#import "Process";
#import "Thread";
Str :: #import "String";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "miniaudio";

VIRTUAL_RATE :: 48000;

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    GetCurrentThreadId :: () -> u32 #foreign kernel32;
    this_thread :: () -> u64 { return GetCurrentThreadId(); }
} else {
    Posix :: #import "POSIX";
    this_thread :: () -> u64 { return cast,no_check(u64) Posix.pthread_self(); }
}

virtual_folder :: () -> string { return environment_variable("MINIAUDIO_VIRTUAL"); }

Tone :: struct {
    frequencies: [2] float64; // one for each channel
    levels: [2] float64;
    rate: float64;
    played: s64;
    calls: s64;
    thread: u64;
}

tone_at :: (tone: Tone, frame: int, channel: int) -> float64 {
    return tone.levels[channel] * sin(TAU * tone.frequencies[channel] * cast(float64) frame / tone.rate);
}

play_tone_f32 :: (tone: *Tone, output: [] float, input: [] float, frames: int) {
    channels := output.count / frames;
    for f: 0..frames - 1 for c: 0..channels - 1 output[f * channels + c] = cast(float) tone_at(tone.*, tone.played + f, c);
    tone.played += frames;
    tone.calls += 1;
    tone.thread = this_thread();
}

play_tone_s16 :: (tone: *Tone, output: [] s16, input: [] s16, frames: int) {
    channels := output.count / frames;
    for f: 0..frames - 1 for c: 0..channels - 1 output[f * channels + c] = cast(s16) (32767 * tone_at(tone.*, tone.played + f, c));
    tone.played += frames;
    tone.calls += 1;
}

Tape :: struct {
    samples: [] float; // interleaved
    channels: int;
    frames: s64; // written by the audio thread
    calls: s64;
}

record_f32 :: (tape: *Tape, output: [] float, input: [] float, frames: int) {
    for input {
        at := tape.frames * tape.channels + it_index;
        if at < tape.samples.count tape.samples[at] = it;
    }
    tape.frames += frames;
    tape.calls += 1;
}

record_s16 :: (tape: *Tape, output: [] s16, input: [] s16, frames: int) {
    for input {
        at := tape.frames * tape.channels + it_index;
        if at < tape.samples.count tape.samples[at] = cast(float) it / 32768;
    }
    tape.frames += frames;
    tape.calls += 1;
}

// The level of one frequency in a stretch of one channel, and the level of everything else. The stretch has to hold whole periods.
measure :: (samples: [] float, channels: int, channel: int, first: int, count: int, frequency: float64, rate: float64) -> level: float64, rest: float64 {
    re, im, power: float64;
    for i: 0..count - 1 {
        x := cast(float64) samples[(first + i) * channels + channel];
        angle := TAU * frequency * i / rate;
        re += x * cos(angle);
        im += x * sin(angle);
        power += x * x;
    }
    level := 2 * sqrt(re * re + im * im) / count;
    rest := power / count - level * level / 2;
    if rest < 0 rest = 0; // rounding; and a NaN stays one
    return level, sqrt(2 * rest);
}

// The stretch of 0.1 s with the least beside the tone. A busy machine can make a server leave gaps, and one such stretch without any shows
// what comes through.
STRETCH_S :: 0.1;

best_stretch :: (tape: Tape, channel: int, frequency: float64, rate: float64) -> level: float64, rest: float64 {
    count := cast(int) (STRETCH_S * rate);
    recorded := min(tape.frames, tape.samples.count / tape.channels);
    best_level, best_rest: float64 = 0, FLOAT64_MAX;
    first := 0;
    while first + count <= recorded {
        level, rest := measure(tape.samples, tape.channels, channel, first, count, frequency, rate);
        // Silence has nothing beside the tone either.
        if level > 0.01 && rest < best_rest { best_level = level; best_rest = rest; }
        first += count / 2;
    }
    return best_level, best_rest;
}

// The device of that name, or null. `name` is also the only kind of device these tests may open.
find_virtual :: (devices: [] Miniaudio_Device_Info, name: string) -> *Miniaudio_Device_Info {
    for * devices {
        if it.name == name return it;
    }
    return null;
}

SINK :: "jai-libs-test";
OTHER_SINK :: "jai-libs-other";
MONITOR :: "Monitor of jai-libs-test";
OTHER_MONITOR :: "Monitor of jai-libs-other";
SILENCE :: "jai-libs-silence"; // The default source. miniaudio 0.11.26 can't name any source without one.

Devices :: struct {
    audio: Miniaudio_Context;
    sinks, sources: [] Miniaudio_Device_Info;
}

// The only place where run.sh's server listens, in the folder that it made.
virtual_server :: () -> string { return tprint("unix:%/run/pulse/native", virtual_folder()); }

// The secret that run.sh made for this run, or "".
virtual_secret :: () -> string {
    text, ok := read_entire_file(tprint("%/secret", virtual_folder()), log_errors = false,, temp);
    if !ok || text.count != 32 return "";
    return text;
}

// Connects to run.sh's server, and proves that it is:
// - PULSE_SERVER names the socket in run.sh's own folder. libpulse then tries no other. This is checked before it connects.
// - A sink of the server is named after the secret in that folder, which only the server from there can know.
// - All devices are of the kind that's made there.
open_pulse :: (t: *Test) -> Devices, bool {
    p: Devices;
    secret := virtual_secret();
    if !expect(secret != "", "no secret in MINIAUDIO_VIRTUAL: nothing is connected to") return p, false;
    if !expect(environment_variable("PULSE_SERVER") == virtual_server(), "PULSE_SERVER isn't run.sh's: nothing is connected to") return p, false;
    error: Miniaudio_Error;
    p.audio, error = open_miniaudio(.PULSEAUDIO);
    if !expect(error.kind == .NONE, error_text(error)) return p, false;
    listed := list_devices(t, *p);
    if !listed return p, false;
    ours := find_virtual(p.sinks, tprint("jai-libs-proof-%", secret)) != null;
    for p.sinks if !Str.begins_with(it.name, "jai-libs-") ours = false;
    for p.sources if !Str.begins_with(it.name, "jai-libs-") && !Str.begins_with(it.name, "Monitor of jai-libs-") ours = false;
    if !find_virtual(p.sinks, SINK) || !find_virtual(p.sinks, OTHER_SINK) ours = false;
    if !find_virtual(p.sources, SILENCE) ours = false;
    if !find_virtual(p.sources, MONITOR) || !find_virtual(p.sources, OTHER_MONITOR) ours = false;
    if !expect(ours, "this isn't run.sh's server: nothing is opened") return p, false;
    return p, true;
}

// The devices as they are now, instead of those from before.
list_devices :: (t: *Test, p: *Devices) -> bool {
    free_devices(p.sinks);
    free_devices(p.sources);
    p.sinks, p.sources = .[], .[];
    e1, e2: Miniaudio_Error;
    p.sinks, e1 = playback_devices(*p.audio);
    p.sources, e2 = capture_devices(*p.audio);
    for p.sinks log(t, "sink \"%\"%", it.name, ifx it.is_default then ", the default" else "");
    for p.sources log(t, "source \"%\"%", it.name, ifx it.is_default then ", the default" else "");
    return expect(e1.kind == .NONE, error_text(e1)) && expect(e2.kind == .NONE, error_text(e2));
}

close_devices :: (p: *Devices) {
    free_devices(p.sinks);
    free_devices(p.sources);
    close(*p.audio);
}

wait_for :: (counter: *s64, at_least: s64) -> bool {
    for 1..500 {
        if counter.* >= at_least return true;
        sleep_milliseconds(10);
    }
    return false;
}

// Plays into `sink` while recording from `source` until there's a second of it, and checks each channel of what came back.
check_round_trip :: (t: *Test, p: *Devices, sink: string, source: string, play_rate: int, play_s16: bool, capture_rate: int, capture_s16: bool) {
    tone: Tone;
    // Lower where the rate is converted, as each conversion by straight lines costs level, by the square of the pitch: see
    // converting_the_rate_costs_level in decode.jai. With WinMM at such rates, several in a row took 1.1% off 1500 Hz. At half the pitch that's a
    // quarter of it.
    tone.frequencies = ifx play_rate == VIRTUAL_RATE && capture_rate == VIRTUAL_RATE then float64.[1000, 1500] else float64.[500, 750];
    tone.levels = .[0.5, 0.25];
    tone.rate = cast(float64) play_rate;
    tape: Tape;
    tape.channels = 2;
    tape.samples = NewArray(capture_rate * 2, float);
    defer array_free(tape.samples);

    playing := Miniaudio_Device_Config.{kind = .PLAYBACK, sample_rate = play_rate, playback_channels = 2, period_ms = 20, playback_device = find_virtual(p.sinks, sink)};
    recording := Miniaudio_Device_Config.{kind = .CAPTURE, sample_rate = capture_rate, capture_channels = 2, period_ms = 20, capture_device = find_virtual(p.sources, source)};
    player, recorder: Miniaudio_Device;
    e1, e2: Miniaudio_Error;
    if play_s16 player, e1 = open_device(*p.audio, playing, *tone, play_tone_s16);
    else        player, e1 = open_device(*p.audio, playing, *tone, play_tone_f32);
    defer close(*player);
    if capture_s16 recorder, e2 = open_device(*p.audio, recording, *tape, record_s16);
    else           recorder, e2 = open_device(*p.audio, recording, *tape, record_f32);
    defer close(*recorder);
    if !expect(e1.kind == .NONE, error_text(e1)) return;
    if !expect(e2.kind == .NONE, error_text(e2)) return;
    expect_equal(player.backend, p.audio.backend);
    expect_equal(player.playback_name, sink);
    expect_equal(recorder.capture_name, source);
    expect_equal(player.sample_rate, play_rate);
    expect_equal(recorder.sample_rate, capture_rate);
    expect_equal(tone.calls, 0);

    e1 = start(*recorder);
    expect(e1.kind == .NONE, error_text(e1));
    e2 = start(*player);
    expect(e2.kind == .NONE, error_text(e2));
    expect(is_started(player) && is_started(recorder));
    expect(wait_for(*tape.frames, capture_rate), "no second of sound in 5 s");
    e1 = stop(*player);
    e2 = stop(*recorder);
    expect(e1.kind == .NONE, error_text(e1));
    expect(e2.kind == .NONE, error_text(e2));
    expect(!is_started(player) && !is_started(recorder));

    // Nothing is called after stop.
    calls := tone.calls;
    sleep_milliseconds(60);
    expect_equal(tone.calls, calls);

    for channel: 0..1 {
        level, rest := best_stretch(tape, channel, tone.frequencies[channel], cast(float64) capture_rate);
        log(t, "channel %: % at % Hz, want %, and % beside it", channel, level, tone.frequencies[channel], tone.levels[channel], rest);
        // A hundredth of the level, and noise 46 dB under it: far more than 16 bits or a resampler add, and far less than a wrong
        // channel, pitch, level or a gap.
        expect_near(level, tone.levels[channel], 0.01 * tone.levels[channel]);
        assert_that(rest, less_than(0.005 * tone.levels[channel]));
    }
}

check_restarts :: (t: *Test, p: *Devices, sink: *Miniaudio_Device_Info) {
    tone := Tone.{frequencies = .[1000, 1000], rate = VIRTUAL_RATE}; // silent, as the other tests play into the same sink at the same time
    device, error := open_device(*p.audio, .{kind = .PLAYBACK, sample_rate = VIRTUAL_RATE, playback_channels = 2, period_ms = 10, playback_device = sink}, *tone, play_tone_f32);
    defer close(*device);
    if !expect(error.kind == .NONE, error_text(error)) return;
    for 1..5 {
        before := tone.calls;
        error = start(*device);
        expect(error.kind == .NONE, error_text(error));
        expect(wait_for(*tone.calls, before + 10), tprint("round %: % calls in 5 s", it, tone.calls - before));
        error = stop(*device);
        expect(error.kind == .NONE, error_text(error));
    }
    expect(tone.thread != this_thread());
}

check_missing_device :: (t: *Test, p: *Devices, sink: *Miniaudio_Device_Info) {
    tone: Tone;
    gone := sink.*;
    id := gone.id.*;
    gone.id = *id;
    id.bytes[0] = #char "x"; // of "jai_libs_test", for example
    device, error := open_device(*p.audio, .{kind = .PLAYBACK, playback_device = *gone}, *tone, play_tone_f32);
    defer close(*device);
    expect(error.kind != .NONE, "a sink that isn't there was opened");
    expect(device.handle == null);
    expect(error.message.count > 0);
}

pulseaudio_lists_devices :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    expect_equal(p.audio.backend, Miniaudio_Backend.PULSEAUDIO);
    expect(find_virtual(p.sinks, SINK).is_default);
    expect(!find_virtual(p.sinks, OTHER_SINK).is_default);
    expect(find_virtual(p.sources, SILENCE).is_default);
    // Not all that are listed: another test takes one away, and it can be gone by now.
    for string.[MONITOR, OTHER_MONITOR, SILENCE] {
        formats, error := native_formats(*p.audio, .CAPTURE, find_virtual(p.sources, it));
        defer array_free(formats);
        expect(error.kind == .NONE, error_text(error));
        expect_equal(formats.count, 1);
    }
    formats, error := native_formats(*p.audio, .PLAYBACK, find_virtual(p.sinks, SINK));
    defer array_free(formats);
    expect(error.kind == .NONE, error_text(error));
    if expect(formats.count == 1, tprint("% formats", formats.count)) {
        expect_equal(formats[0].format, Miniaudio_Format.F32);
        expect_equal(formats[0].channels, 2);
        expect_equal(formats[0].sample_rate, VIRTUAL_RATE);
    }
} @test

pulseaudio_plays_and_records :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    check_round_trip(t, *p, SINK, MONITOR, VIRTUAL_RATE, false, VIRTUAL_RATE, false);
} @test

// 16-bit samples, at rates that neither the server nor the other side has, on the device that isn't the default.
pulseaudio_converts_formats_and_rates :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    check_round_trip(t, *p, OTHER_SINK, OTHER_MONITOR, 44100, true, 32000, true);
} @test

pulseaudio_starts_again_on_its_own_thread :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    check_restarts(t, *p, find_virtual(p.sinks, SINK));
} @test

// Each way to fail has to be an error rather than a crash or a device that stays silent.
pulseaudio_refuses_what_isnt_there :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    check_missing_device(t, *p, find_virtual(p.sinks, SINK));
    tone: Tone;
    loopback, loopback_error := open_device(*p.audio, .{kind = .LOOPBACK}, *tone, play_tone_f32);
    defer close(*loopback);
    expect_equal(loopback_error.kind, Miniaudio_Error_Kind.DEVICE_KIND_NOT_SUPPORTED);
} @test

// A device that goes away while it's playing, as when a headset is unplugged. The callback isn't called any more, and the device can be
// closed.
pulseaudio_device_goes_away :: (t: *Test) {
    if !virtual_folder() skip(t, "not started by tests/virtual/run.sh");
    p, ok := open_pulse(t);
    defer close_devices(*p);
    require(ok);
    // Only now that the server is known, and with its address, so that pactl can't go anywhere else either.
    server := copy_string(tprint("--server=%", virtual_server()));
    defer free(server);
    result, module := run_command("pactl", server, "load-module", "module-null-sink", "sink_name=jai_libs_unplugged", "sink_properties=device.description=jai-libs-unplugged", capture_and_return_output = true,, temp);
    require(result.type == .EXITED && result.exit_code == 0, "pactl couldn't make a sink");
    number := copy_string(Str.trim(module));
    defer free(number);
    plugged := true;
    defer if plugged run_command("pactl", server, "unload-module", number);
    require(list_devices(t, *p));
    sink := find_virtual(p.sinks, "jai-libs-unplugged");
    require(sink != null, "the new sink isn't listed");
    tone := Tone.{frequencies = .[1000, 1000], levels = .[0.1, 0.1], rate = VIRTUAL_RATE};
    device, error := open_device(*p.audio, .{kind = .PLAYBACK, sample_rate = VIRTUAL_RATE, playback_channels = 2, period_ms = 10, playback_device = sink}, *tone, play_tone_f32);
    defer close(*device);
    require(error.kind == .NONE, error_text(error));
    error = start(*device);
    require(error.kind == .NONE, error_text(error));
    require(wait_for(*tone.calls, 10), "it never played");

    result = run_command("pactl", server, "unload-module", number);
    plugged = false;
    expect(result.type == .EXITED && result.exit_code == 0, "pactl couldn't take the sink away");
    sleep_milliseconds(500);
    calls := tone.calls;
    sleep_milliseconds(100);
    expect_equal(tone.calls, calls, "called without a sink");

    // miniaudio 0.11.26 doesn't notice, and closed such a device by waiting for a thread that nothing wakes. So this closes it without
    // stopping it first, on a thread, to see whether it comes back.
    closer: Thread;
    thread_init(*closer, (thread: *Thread) -> s64 {
        close(cast(*Miniaudio_Device) thread.data);
        return 0;
    });
    closer.data = *device;
    thread_start(*closer);
    if !thread_is_done(*closer, 5000) {
        fail(t, "close didn't return in 5 s");
        exit(1); // the device and its context can't be let go of either
    }
    thread_deinit(*closer);
    expect(device.handle == null);
} @test

// ALSA's default device here writes into one file and reads from another, at once rather than in real time, so each callback waits a
// little. That's the real backend and libasound, with exact samples to compare.
alsa_plays_and_records_exactly :: (t: *Test) {
    folder := virtual_folder();
    if !folder skip(t, "not started by tests/virtual/run.sh");
    require(environment_variable("ALSA_CONFIG_PATH") == tprint("%/alsa.conf", folder), "ALSA would use the system's devices");
    config, config_ok := read_entire_file(tprint("%/alsa.conf", folder), log_errors = false,, temp);
    secret := virtual_secret();
    require(config_ok && secret != "" && Str.contains(config, secret), "this isn't run.sh's ALSA configuration");

    Ramp :: struct { frames: s64; wrong: s64; silent: s64; }
    ramp :: (frame: s64) -> s16 { return cast(s16) ((frame % 20000) + 1); }
    play :: (r: *Ramp, output: [] s16, input: [] s16, frames: int) {
        for f: 0..frames - 1 {
            output[f * 2] = ramp(r.frames + f);
            output[f * 2 + 1] = -ramp(r.frames + f);
        }
        r.frames += frames;
        sleep_milliseconds(5);
    }
    record :: (r: *Ramp, output: [] s16, input: [] s16, frames: int) {
        for f: 0..frames - 1 {
            // Silence up to the first sample, and no sample of the ramp is 0.
            if r.frames == r.silent && input[f * 2] == 0 && input[f * 2 + 1] == 0 r.silent += 1;
            else if input[f * 2] != ramp(r.frames - r.silent) || input[f * 2 + 1] != -ramp(r.frames - r.silent) r.wrong += 1;
            r.frames += 1;
        }
        sleep_milliseconds(5);
    }

    // What to record, longer than the test can read.
    LENGTH :: 48000 * 20;
    content := NewArray(LENGTH * 2, s16);
    defer array_free(content);
    for f: 0..LENGTH - 1 {
        content[f * 2] = ramp(f);
        content[f * 2 + 1] = -ramp(f);
    }
    bytes: string;
    bytes.data = cast(*u8) content.data;
    bytes.count = content.count * 2;
    require(write_entire_file(tprint("%/to_record.raw", folder), bytes));

    audio, error := open_miniaudio(.ALSA);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    expect_equal(audio.backend, Miniaudio_Backend.ALSA);

    played: Ramp;
    {
        device, device_error := open_device(*audio, .{kind = .PLAYBACK, sample_rate = 48000, playback_channels = 2, period_frames = 480}, *played, play);
        defer close(*device);
        require(device_error.kind == .NONE, error_text(device_error));
        expect_equal(device.backend, Miniaudio_Backend.ALSA);
        start_error := start(*device);
        expect(start_error.kind == .NONE, error_text(start_error));
        expect(wait_for(*played.frames, 48000), tprint("% frames played in 5 s", played.frames));
        stop_error := stop(*device);
        expect(stop_error.kind == .NONE, error_text(stop_error));
    }
    text, ok := read_entire_file(tprint("%/played.raw", folder));
    defer free(text);
    require(ok, "nothing was played into the file");
    written := text.count / 4;
    expect(written >= 40000, tprint("% frames in the file", written));
    expect(written <= played.frames, tprint("% frames in the file, of % played", written, played.frames));
    samples := cast(*s16) text.data;
    wrong := 0;
    for f: 0..written - 1 if samples[f * 2] != ramp(f) || samples[f * 2 + 1] != -ramp(f) wrong += 1;
    expect_equal(wrong, 0);

    recorded: Ramp;
    device, device_error := open_device(*audio, .{kind = .CAPTURE, sample_rate = 48000, capture_channels = 2, period_frames = 480}, *recorded, record);
    defer close(*device);
    require(device_error.kind == .NONE, error_text(device_error));
    start_error := start(*device);
    expect(start_error.kind == .NONE, error_text(start_error));
    expect(wait_for(*recorded.frames, 48000), tprint("% frames recorded in 5 s", recorded.frames));
    stop_error := stop(*device);
    expect(stop_error.kind == .NONE, error_text(stop_error));
    expect_equal(recorded.silent, 480); // the period that miniaudio holds to make every call one period
    expect_equal(recorded.wrong, 0);
} @test

// ---- A cable ---------------------------------------------------------------------------------------------------------

// A playback device and a recording device that gives back what's played: on Windows and macOS a driver that CI installs when it's asked to
// (see .github/virtual-cable/), and on Linux a sink of run.sh's. Only with MINIAUDIO_CABLE set. The names of its ends are here and not in the
// environment, so that nothing that can be heard is ever opened. They're how the names begin, as WinMM cuts them off after 31 characters. With each
// backend, one after another, as they share the cable.
#if OS == .WINDOWS {
    CABLE_BACKENDS :: Miniaudio_Backend.[.WASAPI, .DSOUND, .WINMM];
    CABLE_SINK   :: "Speakers (VB-Audio Virtual Cabl"; // VB-CABLE
    CABLE_SOURCE :: "CABLE Output (VB-Audio Virtual ";
} else #if OS == .MACOS {
    CABLE_BACKENDS :: Miniaudio_Backend.[.COREAUDIO];
    CABLE_SINK   :: "jai-libs-cable 2ch"; // BlackHole, built under this name
    CABLE_SOURCE :: "jai-libs-cable 2ch";
} else {
    CABLE_BACKENDS :: Miniaudio_Backend.[.PULSEAUDIO];
    CABLE_SINK   :: "jai-libs-cable";
    CABLE_SOURCE :: "Monitor of jai-libs-cable";
}

Cable :: struct {
    backend: Miniaudio_Backend;
    devices: Devices;
    sink, source: *Miniaudio_Device_Info;
}

open_cable :: (t: *Test, backend: Miniaudio_Backend) -> Cable, bool {
    c: Cable;
    c.backend = backend;
    #if OS == .LINUX {
        // The server has to be run.sh's, as for the other tests.
        ours: bool;
        c.devices, ours = open_pulse(t);
        if !ours return c, false;
    } else {
        // A cable of one's own can lead to speakers, so only on GitHub's machines.
        if !expect(environment_variable("RUNNER_ENVIRONMENT") == "github-hosted", "not one of GitHub's machines: nothing is opened") return c, false;
        error: Miniaudio_Error;
        c.devices.audio, error = open_miniaudio(backend);
        if !expect(error.kind == .NONE, error_text(error)) return c, false;
        if !list_devices(t, *c.devices) return c, false;
    }
    for * c.devices.sinks if Str.begins_with(it.name, CABLE_SINK) c.sink = it;
    for * c.devices.sources if Str.begins_with(it.name, CABLE_SOURCE) c.source = it;
    if !expect(c.sink != null && c.source != null, "an end of the cable isn't listed: nothing is opened") return c, false;
    return c, true;
}

// Playing alone, for systems that don't let a program record. The device asks for as much as it plays, at its own pace.
check_playing_keeps_time :: (t: *Test, c: *Cable) {
    tone := Tone.{frequencies = .[1000, 1500], levels = .[0.1, 0.1], rate = VIRTUAL_RATE};
    device, error := open_device(*c.devices.audio, .{kind = .PLAYBACK, sample_rate = VIRTUAL_RATE, playback_channels = 2, period_ms = 10, playback_device = c.sink}, *tone, play_tone_f32);
    defer close(*device);
    if !expect(error.kind == .NONE, error_text(error)) return;
    expect_equal(device.backend, c.backend);
    error = start(*device);
    expect(error.kind == .NONE, error_text(error));
    // From the first second on, so that what's asked for at once at the start doesn't count.
    if !expect(wait_for(*tone.played, VIRTUAL_RATE / 2), "half a second wasn't played in 5 s") return;
    from, began := tone.played, seconds_since_init();
    if !expect(wait_for(*tone.played, from + 2 * VIRTUAL_RATE), "two seconds weren't played in 5 s") return;
    rate := (tone.played - from) / (seconds_since_init() - began);
    error = stop(*device);
    expect(error.kind == .NONE, error_text(error));
    log(t, "% frames a second", rate);
    expect_near(rate, VIRTUAL_RATE, 0.2 * VIRTUAL_RATE);
}

a_cable_gives_back_what_is_played :: (t: *Test) {
    if environment_variable("MINIAUDIO_CABLE") != "yes" skip(t, "no virtual cable");
    for backend: CABLE_BACKENDS {
        c, ok := open_cable(t, backend);
        defer close_devices(*c.devices);
        if !ok continue;
        run(t, tprint("%_playing_keeps_time", backend), (t: *Test, c: *Cable) { check_playing_keeps_time(t, c); }, *c);
        run(t, tprint("%_starts_again", backend), (t: *Test, c: *Cable) { check_restarts(t, *c.devices, c.sink); }, *c);
        run(t, tprint("%_refuses_what_isnt_there", backend), (t: *Test, c: *Cable) { check_missing_device(t, *c.devices, c.sink); }, *c);
        // Last, as a system that doesn't let a program record may also keep it waiting.
        run(t, tprint("%_round_trip", backend), (t: *Test, c: *Cable) {
            check_round_trip(t, *c.devices, c.sink.name, c.source.name, VIRTUAL_RATE, false, VIRTUAL_RATE, false);
        }, *c);
        run(t, tprint("%_converts_formats_and_rates", backend), (t: *Test, c: *Cable) {
            check_round_trip(t, *c.devices, c.sink.name, c.source.name, 44100, true, 32000, true);
        }, *c);
    }
} @test

#if OS == .WINDOWS {
    // CI runs this before it allows recording. WASAPI says what's wrong, and the other two only that it failed.
    recording_without_permission_is_a_clear_error :: (t: *Test) {
        if environment_variable("MINIAUDIO_CABLE") != "refused" skip(t, "only where recording isn't allowed");
        for backend: CABLE_BACKENDS {
            c, ok := open_cable(t, backend);
            defer close_devices(*c.devices);
            if !ok continue;
            tape: Tape;
            device, error := open_device(*c.devices.audio, .{kind = .CAPTURE, capture_channels = 2, capture_device = c.source}, *tape, record_f32);
            defer close(*device);
            log(t, "%: %", backend, error_text(error));
            expect(error.kind != .NONE && device.handle == null, "recording wasn't refused");
            if backend == .WASAPI {
                expect_equal(error.kind, Miniaudio_Error_Kind.DEVICE_FAILED);
                expect(Str.contains(error.message, "Let desktop apps access your microphone"), error.message);
            }
        }
    } @test
}
