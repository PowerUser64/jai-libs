// libebur128: loudness measurement to EBU R 128 and ITU-R BS.1770. It gives the integrated loudness of a programme in
// LUFS, momentary and short-term loudness as audio goes by, the loudness range (LRA) in LU, and sample and true peaks.
//
// ```jai
// #import "Math";
// // One second of a 1 kHz sine at -23 dBFS, the same on both channels of 48 kHz stereo.
// samples: [48000 * 2] float32;
// for *samples it.* = xx (0.0707946 * sin(TAU64 * 1000 * (it_index / 2) / 48000.0));
// summary, error := measure_loudness(samples, channels = 2, sample_rate = 48000);
// assert(error.kind == .NONE);
// assert(abs(summary.integrated - -23.0) < 0.1); // EBU Tech 3341, case 1
// ```
//
// Memory: libebur128 allocates its own state with `malloc`, not `context.allocator`, and [close] frees it. Nothing this
// module returns needs freeing, apart from what [measure_loudness]'s summary says.
//
// The raw C API is in [Ebur128_C], the only name it adds to a plain import. `meter.handle` passes straight to it.

#import "Basic";
#import "Math";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// The raw C API. `meter.handle` passes straight to it.
// The same module again, under a name for users. Importing it from outside, by another path, gives other types on the
// official compiler.
Ebur128_C :: #import,file "c/module.jai";

// What a [Loudness_Meter] measures, chosen when it's opened. Each costs time and memory, so ask for what you'll read.
// Some imply others, as in libebur128: every meter has `.MOMENTARY`, `.RANGE` brings `.SHORT_TERM`, and `.TRUE_PEAK`
// brings `.SAMPLE_PEAK`. [open_loudness_meter] adds those, and `meter.mode` shows the result.
Loudness_Mode :: enum_flags u8 {
    MOMENTARY; // [momentary_loudness]: the last 400 ms
    SHORT_TERM; // [short_term_loudness]: the last 3 s
    INTEGRATED; // [integrated_loudness] and [relative_threshold]: everything so far, gated
    RANGE; // [loudness_range], EBU Tech 3342
    SAMPLE_PEAK; // [sample_peak]
    TRUE_PEAK; // [true_peak], from 4x oversampling below 96 kHz
    HISTOGRAM; // Keeps a histogram instead of every block: constant memory, results rounded to 0.1 LU
}

// What [open_loudness_meter] measures if not told: everything but `.HISTOGRAM`.
LOUDNESS_ALL :: Loudness_Mode.MOMENTARY | .SHORT_TERM | .INTEGRATED | .RANGE | .SAMPLE_PEAK | .TRUE_PEAK;

// The role of one channel, which sets its weight in the sum. By default channels 0 to 5 are `.LEFT`, `.RIGHT`,
// `.CENTER`, `.UNUSED` (the LFE of 5.1), `.LEFT_SURROUND` and `.RIGHT_SURROUND`, and any others are `.UNUSED`. The
// names beginning `M`, `U`, `T` and `B` are ITU-R BS.2051 loudspeaker positions: `MP030` is M+030, `MM030` M-030.
Loudness_Channel :: enum s32 {
    UNUSED :: 0; // Not counted, as for an LFE channel
    LEFT :: 1;
    RIGHT :: 2;
    CENTER :: 3;
    LEFT_SURROUND :: 4; // Weighted 1.41, +1.5 dB
    RIGHT_SURROUND :: 5; // Weighted 1.41, +1.5 dB
    DUAL_MONO :: 6; // Mono meant for two speakers, so counted twice. Only for channel 0 of a mono meter
    MP030 :: 1;
    MM030 :: 2;
    MP000 :: 3;
    MP110 :: 4;
    MM110 :: 5;
    MP_SC :: 7;
    MM_SC :: 8;
    MP060 :: 9;
    MM060 :: 10;
    MP090 :: 11;
    MM090 :: 12;
    MP135 :: 13;
    MM135 :: 14;
    MP180 :: 15;
    UP000 :: 16;
    UP030 :: 17;
    UM030 :: 18;
    UP045 :: 19;
    UM045 :: 20;
    UP090 :: 21;
    UM090 :: 22;
    UP110 :: 23;
    UM110 :: 24;
    UP135 :: 25;
    UM135 :: 26;
    UP180 :: 27;
    TP000 :: 28;
    BP000 :: 29;
    BP045 :: 30;
    BM045 :: 31;
}

// What went wrong, for callers who branch on it.
Loudness_Error_Kind :: enum u8 {
    NONE;
    NOT_OPEN; // A zero, closed or broken [Loudness_Meter]
    INVALID_ARGUMENT; // A channel count, sample rate, duration or buffer the meter can't take
    WRONG_MODE; // The meter wasn't opened to measure that: see [Loudness_Mode]
    INVALID_CHANNEL; // A channel index out of range, or `.DUAL_MONO` anywhere but channel 0 of a mono meter
    OUT_OF_MEMORY;
}

// An error from this module. `kind` is what to branch on; `code` is libebur128's own number, or 0 where this module
// found the problem first; `message` is in temporary storage, or static. Errors never need freeing.
Loudness_Error :: struct {
    kind: Loudness_Error_Kind;
    code: s32;
    message: string;
}

// The error as one line, in temporary storage: "no error", or "WRONG_MODE: ebur128.loudness_range: ...".
//
// ```jai
// #import "String";
// assert(error_text(Loudness_Error.{}) == "no error");
// _, error := open_loudness_meter(channels = 0, sample_rate = 48000);
// assert(error.kind == .INVALID_ARGUMENT);
// assert(begins_with(error_text(error), "INVALID_ARGUMENT: ebur128.open_loudness_meter: "));
// ```
error_text :: (error: Loudness_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// One measurement in progress: open it with [open_loudness_meter], give it audio with [add_frames], read it at any
// time, and [close] it. The fields are for reading; change them through the procedures.
//
// A zero or closed meter gives `.NOT_OPEN` errors rather than crashing. Don't share one between threads; separate
// meters may run on separate threads.
Loudness_Meter :: struct {
    handle: *C.ebur128_state;
    channels: int;
    sample_rate: int;
    mode: Loudness_Mode; // With the modes others imply added
    frames: int; // Frames added so far: [add_frames] adds `samples.count / channels`
    error: Loudness_Error; // Set by a [readings] loop that stopped early, and cleared when one starts
}

// Opens a meter for interleaved audio of `channels` channels, from 1 to 64, at `sample_rate` Hz, from 16 to 2822400.
// Pair it with [close], which is safe even when this fails.
//
// ```jai
// meter, error := open_loudness_meter(channels = 2, sample_rate = 44100, mode = .INTEGRATED | .TRUE_PEAK);
// defer close(*meter);
// assert(error.kind == .NONE);
// assert(meter.mode == .MOMENTARY | .INTEGRATED | .SAMPLE_PEAK | .TRUE_PEAK);
// ```
open_loudness_meter :: (channels: int, sample_rate: int, mode := LOUDNESS_ALL) -> Loudness_Meter, Loudness_Error {
    error := check_format("open_loudness_meter", channels, sample_rate);
    if error.kind return .{}, error;
    effective := implied_modes(mode);
    m: Loudness_Meter;
    m.handle = C.ebur128_init(xx channels, xx sample_rate, to_c_mode(effective));
    if !m.handle return .{}, .{ .OUT_OF_MEMORY, 0, "ebur128.open_loudness_meter: libebur128 couldn't allocate the meter" };
    m.channels = channels;
    m.sample_rate = sample_rate;
    m.mode = effective;
    return m, .{};
} @Opens

// Frees what a [Loudness_Meter] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (m: *Loudness_Meter) {
    if m.handle C.ebur128_destroy(*m.handle);
    m.* = .{};
}

// Measures audio in one call: interleaved samples of `channels` channels, of `s16`, `s32`, `float32` or `float64`.
// Floats are full scale at 1.0, integers at their type's limit. The channels have their default roles: see
// [Loudness_Channel]. Peaks are the highest over all channels.
//
// ```jai
// #import "Math";
// silence: [4800] s16;
// summary, error := measure_loudness(silence, channels = 1, sample_rate = 48000);
// assert(error.kind == .NONE);
// assert(summary.integrated == -FLOAT64_INFINITY && summary.true_peak == 0);
// ```
measure_loudness :: (samples: [] $T, channels: int, sample_rate: int) -> Loudness_Summary, Loudness_Error
#modify {
    ok, message := sample_type_modify(T, "measure_loudness");
    return ok, message;
} {
    result, error := measure_any(samples, channels, sample_rate);
    return result, error;
} @UseResult

// What [measure_loudness] found. Nothing in it needs freeing.
Loudness_Summary :: struct {
    integrated: float64; // LUFS. Minus infinity for silence, or under 400 ms of audio
    range: float64; // LRA, in LU. 0 for under 3 s of audio
    sample_peak: float64; // Highest sample, as a fraction of full scale. [peak_to_db] gives dBFS
    true_peak: float64; // Highest interpolated peak, as a fraction of full scale. [peak_to_db] gives dBTP
    relative_threshold: float64; // LUFS: the gate below which blocks didn't count towards `integrated`. -70 for silence
}

// Adds interleaved audio, of `s16`, `s32`, `float32` or `float64`, with full scale at 1.0 for floats and at the type's
// limit for integers. Pieces may be any whole number of frames, and their size makes no difference. Fails on a count
// that isn't a whole number of frames, or if libebur128 runs out of memory.
//
// ```jai
// meter := open_loudness_meter(1, 48000);
// defer close(*meter);
// assert(add_frames(*meter, float32.[0, 0.5, 0, -0.5]).kind == .NONE);
// assert(meter.frames == 4 && sample_peak(meter) == 0.5);
// assert(add_frames(*meter, s16.[0, 0, 0]).kind == .NONE);
// ```
add_frames :: (m: *Loudness_Meter, samples: [] $T) -> Loudness_Error
#modify {
    ok, message := sample_type_modify(T, "add_frames");
    return ok, message;
} {
    if !m.handle return not_open("add_frames");
    if samples.count % m.channels {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.add_frames: % samples don't divide into % channels", samples.count, m.channels) };
    }
    frames := samples.count / m.channels;
    if !frames return .{};
    #if T == s16 code := C.ebur128_add_frames_short(m.handle, samples.data, xx frames);
    else #if T == s32 code := C.ebur128_add_frames_int(m.handle, samples.data, xx frames);
    else #if T == float32 code := C.ebur128_add_frames_float(m.handle, samples.data, xx frames);
    else code := C.ebur128_add_frames_double(m.handle, samples.data, xx frames);
    if code return from_code(code, "add_frames");
    m.frames += frames;
    return .{};
}

// The loudness of the last 400 ms, in LUFS. Every meter has this. Minus infinity for silence; before 400 ms of audio
// has arrived, what's missing counts as silence.
momentary_loudness :: (m: Loudness_Meter) -> lufs: float64, Loudness_Error {
    if !m.handle return -FLOAT64_INFINITY, not_open("momentary_loudness");
    out: float64;
    code := C.ebur128_loudness_momentary(m.handle, *out);
    if code return -FLOAT64_INFINITY, from_code(code, "momentary_loudness");
    return out, .{};
} @UseResult

// The loudness of the last 3 s, in LUFS. Needs `.SHORT_TERM`, or a [set_max_window] of at least 3000 ms. Minus infinity
// for silence; before 3 s of audio has arrived, what's missing counts as silence.
short_term_loudness :: (m: Loudness_Meter) -> lufs: float64, Loudness_Error {
    if !m.handle return -FLOAT64_INFINITY, not_open("short_term_loudness");
    out: float64;
    code := C.ebur128_loudness_shortterm(m.handle, *out);
    if code == CODE_INVALID_MODE {
        return -FLOAT64_INFINITY, wrong_mode("short_term_loudness", "needs .SHORT_TERM, or a max window of at least 3000 ms");
    }
    if code return -FLOAT64_INFINITY, from_code(code, "short_term_loudness");
    return out, .{};
} @UseResult

// The loudness of the last `milliseconds`, in LUFS. It may be no longer than the meter's window: 3000 ms with
// `.SHORT_TERM`, 400 ms without, or what [set_max_window] set.
window_loudness :: (m: Loudness_Meter, milliseconds: int) -> lufs: float64, Loudness_Error {
    if !m.handle return -FLOAT64_INFINITY, not_open("window_loudness");
    if milliseconds <= 0 || milliseconds > MAX_MILLISECONDS {
        return -FLOAT64_INFINITY, .{ .INVALID_ARGUMENT, 0, tprint("ebur128.window_loudness: the window must be from 1 to % ms, not %", MAX_MILLISECONDS, milliseconds) };
    }
    out: float64;
    code := C.ebur128_loudness_window(m.handle, xx milliseconds, *out);
    if code == CODE_INVALID_MODE {
        return -FLOAT64_INFINITY, wrong_mode("window_loudness", tprint("% ms is longer than the meter's window; raise it with set_max_window", milliseconds));
    }
    if code return -FLOAT64_INFINITY, from_code(code, "window_loudness");
    return out, .{};
} @UseResult

// The integrated loudness of everything so far, in LUFS, gated as BS.1770 says. Needs `.INTEGRATED`. Minus infinity
// for silence or for under 400 ms of audio.
//
// ```jai
// meter := open_loudness_meter(2, 48000, .MOMENTARY);
// defer close(*meter);
// _, error := integrated_loudness(meter);
// assert(error.kind == .WRONG_MODE);
// ```
integrated_loudness :: (m: Loudness_Meter) -> lufs: float64, Loudness_Error {
    if !m.handle return -FLOAT64_INFINITY, not_open("integrated_loudness");
    if !(m.mode & .INTEGRATED) return -FLOAT64_INFINITY, wrong_mode("integrated_loudness", "needs .INTEGRATED");
    out: float64;
    code := C.ebur128_loudness_global(m.handle, *out);
    if code return -FLOAT64_INFINITY, from_code(code, "integrated_loudness");
    return out, .{};
} @UseResult

// The integrated loudness of several meters' audio taken together, as if one programme, in LUFS: for a programme
// measured in parts, or channels measured separately. Every meter needs `.INTEGRATED`. Call it as
// `integrated_loudness(*a, *b)`, or with `..meters` for an array of pointers.
integrated_loudness :: (meters: ..*Loudness_Meter) -> lufs: float64, Loudness_Error {
    handles, error := handles_for(meters, .INTEGRATED, "integrated_loudness");
    if error.kind return -FLOAT64_INFINITY, error;
    out: float64;
    code := C.ebur128_loudness_global_multiple(handles.data, xx handles.count, *out);
    if code return -FLOAT64_INFINITY, from_code(code, "integrated_loudness");
    return out, .{};
} @UseResult

// The loudness range (LRA) of everything so far, in LU, as EBU Tech 3342 defines it: how widely the short-term
// loudness spreads, between its 10th and 95th percentiles. Needs `.RANGE`. 0 for under 3 s of audio.
loudness_range :: (m: Loudness_Meter) -> lu: float64, Loudness_Error {
    if !m.handle return 0, not_open("loudness_range");
    if !(m.mode & .RANGE) return 0, wrong_mode("loudness_range", "needs .RANGE");
    out: float64;
    code := C.ebur128_loudness_range(m.handle, *out);
    if code return 0, from_code(code, "loudness_range");
    return out, .{};
} @UseResult

// The loudness range of several meters' audio taken together, in LU, as `loudness_range(*a, *b)`. Every meter needs
// `.RANGE`.
loudness_range :: (meters: ..*Loudness_Meter) -> lu: float64, Loudness_Error {
    handles, error := handles_for(meters, .RANGE, "loudness_range");
    if error.kind return 0, error;
    out: float64;
    code := C.ebur128_loudness_range_multiple(handles.data, xx handles.count, *out);
    if code return 0, from_code(code, "loudness_range");
    return out, .{};
} @UseResult

// The level, in LUFS, below which blocks don't count towards [integrated_loudness]: 10 LU below the loudness of the
// blocks above -70 LUFS. Needs `.INTEGRATED`. -70 before any block is above that.
relative_threshold :: (m: Loudness_Meter) -> lufs: float64, Loudness_Error {
    if !m.handle return -70, not_open("relative_threshold");
    if !(m.mode & .INTEGRATED) return -70, wrong_mode("relative_threshold", "needs .INTEGRATED");
    out: float64;
    code := C.ebur128_relative_threshold(m.handle, *out);
    if code return -70, from_code(code, "relative_threshold");
    return out, .{};
} @UseResult

// The highest absolute sample on `channel` so far, as a fraction of full scale. Needs `.SAMPLE_PEAK`.
sample_peak :: (m: Loudness_Meter, channel: int) -> float64, Loudness_Error {
    result, error := peak(m, channel, C.ebur128_sample_peak, .SAMPLE_PEAK, "sample_peak");
    return result, error;
} @UseResult

// The highest absolute sample on any channel so far, as a fraction of full scale. Needs `.SAMPLE_PEAK`.
sample_peak :: (m: Loudness_Meter) -> float64, Loudness_Error {
    result, error := highest_peak(m, C.ebur128_sample_peak, .SAMPLE_PEAK, "sample_peak");
    return result, error;
} @UseResult

// The highest sample on `channel` in the last [add_frames] call only. Needs `.SAMPLE_PEAK`.
last_sample_peak :: (m: Loudness_Meter, channel: int) -> float64, Loudness_Error {
    result, error := peak(m, channel, C.ebur128_prev_sample_peak, .SAMPLE_PEAK, "last_sample_peak");
    return result, error;
} @UseResult

// The highest true peak on `channel` so far, as a fraction of full scale: the peak between samples as well as at them,
// found by oversampling 4x below 96 kHz and 2x below 192 kHz. Needs `.TRUE_PEAK`. Upstream says the method may change
// between versions, so don't compare results across them.
//
// ```jai
// #import "Math";
// // A sine at a quarter of the sample rate, sampled 45 degrees off its peaks: every sample is 0.354 or -0.354.
// samples: [4800] float32;
// for *samples it.* = xx (0.5 * sin(TAU64 * it_index / 4 + TAU64 / 8));
// meter := open_loudness_meter(1, 48000, .TRUE_PEAK);
// defer close(*meter);
// add_frames(*meter, samples);
// assert(abs(peak_to_db(sample_peak(meter, 0)) - -9.03) < 0.01);
// assert(abs(peak_to_db(true_peak(meter, 0)) - -6.02) < 0.4); // EBU Tech 3341, case 16
// ```
true_peak :: (m: Loudness_Meter, channel: int) -> float64, Loudness_Error {
    result, error := peak(m, channel, C.ebur128_true_peak, .TRUE_PEAK, "true_peak");
    return result, error;
} @UseResult

// The highest true peak on any channel so far, as a fraction of full scale. Needs `.TRUE_PEAK`.
true_peak :: (m: Loudness_Meter) -> float64, Loudness_Error {
    result, error := highest_peak(m, C.ebur128_true_peak, .TRUE_PEAK, "true_peak");
    return result, error;
} @UseResult

// The highest true peak on `channel` in the last [add_frames] call only. Needs `.TRUE_PEAK`. The interpolation looks
// back a few samples, so the start of a call still sees the end of the one before.
last_true_peak :: (m: Loudness_Meter, channel: int) -> float64, Loudness_Error {
    result, error := peak(m, channel, C.ebur128_prev_true_peak, .TRUE_PEAK, "last_true_peak");
    return result, error;
} @UseResult

// A peak as a fraction of full scale, in dB: dBFS for a sample peak, dBTP for a true peak. Minus infinity for 0.
//
// ```jai
// #import "Math";
// assert(peak_to_db(1) == 0 && abs(peak_to_db(0.5) - -6.0206) < 0.0001);
// ```
peak_to_db :: (peak: float64) -> float64 {
    if peak <= 0 return -FLOAT64_INFINITY;
    return 20 * log(peak) / log(10.0);
} @UseResult

// Sets the role of channel `index`, which decides its weight. Fails on an index out of range, or on `.DUAL_MONO`
// anywhere but channel 0 of a mono meter.
//
// ```jai
// meter := open_loudness_meter(6, 48000);
// defer close(*meter);
// assert(set_channel(*meter, 3, .UNUSED).kind == .NONE);
// assert(set_channel(*meter, 6, .LEFT).kind == .INVALID_CHANNEL);
// assert(set_channel(*meter, 0, .DUAL_MONO).kind == .INVALID_CHANNEL);
// ```
set_channel :: (m: *Loudness_Meter, index: int, role: Loudness_Channel) -> Loudness_Error {
    if !m.handle return not_open("set_channel");
    if index < 0 || index >= m.channels {
        return .{ .INVALID_CHANNEL, 0, tprint("ebur128.set_channel: channel % is out of range for % channels", index, m.channels) };
    }
    // Checked here too, because libebur128 also prints a complaint to stderr.
    if role == .DUAL_MONO && m.channels != 1 {
        return .{ .INVALID_CHANNEL, 0, tprint("ebur128.set_channel: .DUAL_MONO is only for a mono meter, not one with % channels", m.channels) };
    }
    if role < .UNUSED || role > .BM045 {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.set_channel: % isn't a channel role", cast(s32) role) };
    }
    code := C.ebur128_set_channel(m.handle, xx index, xx role);
    if code return from_code(code, "set_channel");
    return .{};
}

// Changes the channel count or sample rate, keeping what's been measured for integrated loudness and range. The
// unfinished 100 ms block is lost, and a new channel count resets the channel roles and peaks. Doing nothing, when
// neither changes, isn't an error. If libebur128 runs out of memory, the meter is closed.
change_parameters :: (m: *Loudness_Meter, channels: int, sample_rate: int) -> Loudness_Error {
    if !m.handle return not_open("change_parameters");
    error := check_format("change_parameters", channels, sample_rate);
    if error.kind return error;
    code := C.ebur128_change_parameters(m.handle, xx channels, xx sample_rate);
    if code == CODE_NO_CHANGE return .{};
    if code {
        close(m); // libebur128 says the state is unusable now
        return from_code(code, "change_parameters");
    }
    m.channels = channels;
    m.sample_rate = sample_rate;
    return .{};
}

// Sets the longest window [window_loudness] can use, in ms. It can't go below 3000 ms with `.SHORT_TERM`, or 400 ms
// otherwise: a smaller value gives that. This empties the audio buffer, so momentary and short-term loudness start
// again; integrated loudness and range keep their history. If libebur128 runs out of memory, the meter is closed.
set_max_window :: (m: *Loudness_Meter, milliseconds: int) -> Loudness_Error {
    if !m.handle return not_open("set_max_window");
    if milliseconds <= 0 || milliseconds > MAX_MILLISECONDS {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.set_max_window: the window must be from 1 to % ms, not %", MAX_MILLISECONDS, milliseconds) };
    }
    code := C.ebur128_set_max_window(m.handle, xx milliseconds);
    if code == CODE_NO_CHANGE return .{};
    if code {
        close(m);
        return from_code(code, "set_max_window");
    }
    return .{};
}

// Limits how much history integrated loudness and range keep, in ms, so that a long-running meter uses bounded
// memory: they then describe the last `milliseconds` only. The least is 3000 ms with `.RANGE`, 400 ms otherwise.
// `.HISTOGRAM` meters ignore this, as their memory is fixed anyway. The default keeps everything.
set_max_history :: (m: *Loudness_Meter, milliseconds: int) -> Loudness_Error {
    if !m.handle return not_open("set_max_history");
    if milliseconds <= 0 || milliseconds > MAX_MILLISECONDS {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.set_max_history: the history must be from 1 to % ms, not %", MAX_MILLISECONDS, milliseconds) };
    }
    code := C.ebur128_set_max_history(m.handle, xx milliseconds);
    if code == CODE_NO_CHANGE return .{};
    if code return from_code(code, "set_max_history");
    return .{};
}

// What a [readings] loop gives for each step. Plain values, so `it` can be kept.
Loudness_Reading :: struct {
    seconds: float64; // The time at the end of this step, from the start of the meter's audio
    momentary: float64; // LUFS
    short_term: float64; // LUFS, or NaN if the meter can't measure it: see [short_term_loudness]
}

// Feeds `samples` to the meter a step at a time, giving the momentary and short-term loudness after each, as a level
// meter shows them. Use it in a `for`, which needs a plain `#import "ebur128"`.
//
// The last step may be short. If adding audio fails, the loop stops and `meter.error` says why; it's cleared when a
// loop starts. EBU R 128 asks for at least 10 readings a second, which is the default.
//
// ```jai
// #import "Math";
// tone: [48000] float32;
// for *tone it.* = xx (0.1 * sin(TAU64 * 1000 * it_index / 48000.0));
// meter := open_loudness_meter(1, 48000, .MOMENTARY);
// defer close(*meter);
// loudest: float64 = -FLOAT64_INFINITY;
// for reading: readings(*meter, tone, interval_ms = 100) loudest = max(loudest, reading.momentary);
// assert(meter.error.kind == .NONE && meter.frames == 48000);
// assert(abs(loudest - -23.0) < 0.1); // a mono sine at -20 dBFS: 3 dB below the stereo one
// ```
readings :: (m: *Loudness_Meter, samples: [] $T, interval_ms := 100) -> Loudness_Readings(T)
#modify {
    ok, message := sample_type_modify(T, "readings");
    return ok, message;
} {
    return .{ meter = m, samples = samples, interval_ms = interval_ms };
}

// The loop [readings] makes. `it` is a [Loudness_Reading], and `it_index` counts steps.
Loudness_Readings :: struct(T: Type) {
    meter: *Loudness_Meter;
    samples: [] T;
    interval_ms: int;
}

for_expansion :: (r: Loudness_Readings, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ebur128.readings: this goes forward, by value";
    m := r.meter;
    m.error = .{};
    it_index := -1;
    if !m.handle {
        m.error = not_open("readings");
    } else if r.interval_ms <= 0 {
        m.error = .{ .INVALID_ARGUMENT, 0, tprint("ebur128.readings: the interval must be at least 1 ms, not %", r.interval_ms) };
    } else if r.samples.count % m.channels {
        m.error = .{ .INVALID_ARGUMENT, 0, tprint("ebur128.readings: % samples don't divide into % channels", r.samples.count, m.channels) };
    } else {
        step := max(1, m.sample_rate * r.interval_ms / 1000) * m.channels;
        done := 0;
        while done < r.samples.count {
            piece: [] r.T;
            piece.data = r.samples.data + done;
            piece.count = min(step, r.samples.count - done);
            error := add_frames(m, piece);
            if error.kind {
                m.error = error;
                break;
            }
            done += piece.count;
            it_index += 1;
            it: Loudness_Reading;
            it.seconds = cast(float64) m.frames / m.sample_rate;
            it.momentary = momentary_loudness(m);
            short_term, short_error := short_term_loudness(m);
            it.short_term = ifx short_error.kind then FLOAT64_NAN else short_term;
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// The version of libebur128 linked, such as "1.2.6", in temporary storage.
ebur128_version :: () -> string {
    major, minor, patch: s32;
    C.ebur128_get_version(*major, *minor, *patch);
    return tprint("%.%.%", major, minor, patch);
} @UseResult

#scope_file

// libebur128's limits: VALIDATE_MAX_CHANNELS and VALIDATE_MAX_SAMPLERATE in ebur128.c.
MAX_CHANNELS :: 64;

MIN_SAMPLE_RATE :: 16;
MAX_SAMPLE_RATE :: 2822400;
// Durations go to C as unsigned long, 32 bits on Windows. This is over 24 days.
MAX_MILLISECONDS :: 0x7fff_ffff;

// libebur128's return codes, as the s32 its functions return.
CODE_NOMEM :: cast(s32) C.error.ERROR_NOMEM;
CODE_INVALID_MODE :: cast(s32) C.error.ERROR_INVALID_MODE;
CODE_INVALID_CHANNEL_INDEX :: cast(s32) C.error.ERROR_INVALID_CHANNEL_INDEX;
CODE_NO_CHANGE :: cast(s32) C.error.ERROR_NO_CHANGE;

FLOAT64_NAN :: #run -> float64 {
    zero := 0.0;
    return zero / zero;
};

check_format :: (procedure: string, channels: int, sample_rate: int) -> Loudness_Error {
    if channels < 1 || channels > MAX_CHANNELS {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.%: channels must be from 1 to %, not %", procedure, MAX_CHANNELS, channels) };
    }
    if sample_rate < MIN_SAMPLE_RATE || sample_rate > MAX_SAMPLE_RATE {
        return .{ .INVALID_ARGUMENT, 0, tprint("ebur128.%: the sample rate must be from % to % Hz, not %", procedure, MIN_SAMPLE_RATE, MAX_SAMPLE_RATE, sample_rate) };
    }
    return .{};
}

implied_modes :: (mode: Loudness_Mode) -> Loudness_Mode {
    result := mode | .MOMENTARY;
    if result & .RANGE result |= .SHORT_TERM;
    if result & .TRUE_PEAK result |= .SAMPLE_PEAK;
    return result;
}

// The bits of Loudness_Mode are libebur128's own; its named modes also carry what they imply.
to_c_mode :: (mode: Loudness_Mode) -> s32 {
    result: u32;
    if mode & .MOMENTARY result |= xx C.mode.M;
    if mode & .SHORT_TERM result |= xx C.mode.S;
    if mode & .INTEGRATED result |= xx C.mode.I;
    if mode & .RANGE result |= xx C.mode.LRA;
    if mode & .SAMPLE_PEAK result |= xx C.mode.SAMPLE_PEAK;
    if mode & .TRUE_PEAK result |= xx C.mode.TRUE_PEAK;
    if mode & .HISTOGRAM result |= xx C.mode.HISTOGRAM;
    return xx result;
}

not_open :: (procedure: string) -> Loudness_Error {
    return .{ .NOT_OPEN, 0, tprint("ebur128.%: this Loudness_Meter isn't open; get one from open_loudness_meter", procedure) };
}

wrong_mode :: (procedure: string, what: string) -> Loudness_Error {
    return .{ .WRONG_MODE, CODE_INVALID_MODE, tprint("ebur128.%: %", procedure, what) };
}

from_code :: (code: s32, procedure: string) -> Loudness_Error {
    if code == {
        case CODE_NOMEM; return .{ .OUT_OF_MEMORY, code, tprint("ebur128.%: libebur128 ran out of memory", procedure) };
        case CODE_INVALID_MODE; return .{ .WRONG_MODE, code, tprint("ebur128.%: the meter wasn't opened for this", procedure) };
        case CODE_INVALID_CHANNEL_INDEX; return .{ .INVALID_CHANNEL, code, tprint("ebur128.%: libebur128 refused the channel", procedure) };
    }
    return .{ .INVALID_ARGUMENT, code, tprint("ebur128.%: libebur128 returned %", procedure, code) };
}

Peak_Query :: #type (st: *C.ebur128_state, channel_number: u32, out: *float64) -> s32 #c_call;

peak :: (m: Loudness_Meter, channel: int, query: Peak_Query, needs: Loudness_Mode, procedure: string) -> float64, Loudness_Error {
    if !m.handle return 0, not_open(procedure);
    if !(m.mode & needs) return 0, wrong_mode(procedure, tprint("needs .%", needs));
    if channel < 0 || channel >= m.channels {
        return 0, .{ .INVALID_CHANNEL, 0, tprint("ebur128.%: channel % is out of range for % channels", procedure, channel, m.channels) };
    }
    out: float64;
    code := query(m.handle, xx channel, *out);
    if code return 0, from_code(code, procedure);
    return out, .{};
}

highest_peak :: (m: Loudness_Meter, query: Peak_Query, needs: Loudness_Mode, procedure: string) -> float64, Loudness_Error {
    if !m.handle return 0, not_open(procedure);
    highest: float64;
    for 0..m.channels - 1 {
        value, error := peak(m, it, query, needs, procedure);
        if error.kind return 0, error;
        highest = max(highest, value);
    }
    return highest, .{};
}

handles_for :: (meters: [] *Loudness_Meter, needs: Loudness_Mode, procedure: string) -> [] *C.ebur128_state, Loudness_Error {
    if !meters.count return .[], .{ .INVALID_ARGUMENT, 0, tprint("ebur128.%: no meters given", procedure) };
    handles := NewArray(meters.count, *C.ebur128_state,, temp);
    for meters {
        if !it || !it.handle return .[], .{ .NOT_OPEN, 0, tprint("ebur128.%: meter % isn't open", procedure, it_index) };
        if !(it.mode & needs) return .[], wrong_mode(procedure, tprint("meter % needs .%", it_index, needs));
        handles[it_index] = it.handle;
    }
    return handles, .{};
}

#scope_module

measure_any :: (samples: [] $T, channels: int, sample_rate: int) -> Loudness_Summary, Loudness_Error {
    meter, error := open_loudness_meter(channels, sample_rate, LOUDNESS_ALL);
    defer close(*meter);
    if error.kind return .{}, error;
    error = add_frames(*meter, samples);
    if error.kind return .{}, error;
    s: Loudness_Summary;
    s.integrated = integrated_loudness(meter);
    s.range = loudness_range(meter);
    s.sample_peak = sample_peak(meter);
    s.true_peak = true_peak(meter);
    s.relative_threshold = relative_threshold(meter);
    return s, .{};
}

sample_type_modify :: (T: Type, procedure: string) -> bool, string {
    if T == s16 || T == s32 || T == float32 || T == float64 return true, "";
    return false, tprint("ebur128.%: samples must be s16, s32, float32 or float64, not %", procedure, T);
}
