// SPDX-License-Identifier: GPL-2.0-or-later
// Audacity's high-quality time stretching and pitch shifting, in pure Jai: a port of StaffPad's TimeAndPitch with
// Audacity's formant shifter. It needs no C library, so it also runs under `-interp` and in `#run`.
//
// ```jai
// tone := NewArray(44100, float32,, temp);
// for *tone it.* = (cast(float32) (it_index % 100)) / 400;
// longer := stretch(tone, 2.0,, temp);
// assert(longer.count == 88200);
// ```
//
// Memory: output comes from `context.allocator`, and everything a [Stretcher] or [Time_And_Pitch] holds comes from
// `context.allocator` at `init` and goes back to that same allocator at `deinit`. Error messages are static text.
//
// LICENSE: GNU GPL, version 2 or later. A program that imports this module and is distributed must, as a whole, be
// offered under GPL-compatible terms with its source. See LICENSE, NOTICE and README.md.

#import "Basic";
#import "Math";

#load "math.jai";
#load "fft.jai";
#load "time_and_pitch.jai";

// Stretches mono audio to `ratio` times its length, keeping its pitch: 2 is half speed. `pitch` shifts independently:
// 2 is an octave up. `sample_rate` chooses the window (4096 samples at 44.1 kHz) unless you give `fft_size`.
// `preserve_formants` keeps voices natural under pitch shifts, using a 2048 window; only `pitch` != 1 changes the sound.
//
// Returns `round(samples.count * ratio)` new samples from `context.allocator`, aligned with the input: the latency has
// been trimmed. On failure it returns no samples and a message. A ratio within a millionth of 1, with `pitch` 1, copies.
//
// ```jai
// input := NewArray(10000, float32,, temp);
// for *input it.* = (cast(float32) (it_index % 100)) / 400;
// faster, error := stretch(input, 0.5, pitch = 1.25,, temp);
// assert(error == "" && faster.count == 5000);
// ```
stretch :: (samples: [] float32, ratio: float64, pitch: float64 = 1.0, sample_rate := 44100, preserve_formants := false, fft_size := 0, reduce_imaging := true) -> [] float32, error: string {
    s: Stretcher;
    ok, error := init(*s, 1, ratio, pitch, sample_rate, preserve_formants, fft_size, reduce_imaging);
    if !ok return .[], error;
    defer deinit(*s);

    output := NewArray(output_frames(samples.count, ratio), float32);
    done := 0;
    remaining := samples;
    while remaining.count {
        consumed := push(*s, remaining);
        advance(*remaining, consumed);
        done += pull(*s, from(output, done));
    }
    finish(*s);
    while done < output.count done += pull(*s, from(output, done));
    return output, "";
}

// Stereo. Peaks are found on the mid channel and both channels lock to them, which keeps the stereo image stable. Each
// channel comes back as a new slice from `context.allocator`.
stretch :: (left: [] float32, right: [] float32, ratio: float64, pitch: float64 = 1.0, sample_rate := 44100, preserve_formants := false, fft_size := 0, reduce_imaging := true) -> left: [] float32, right: [] float32, error: string {
    if left.count != right.count return .[], .[], "left and right must have the same length";
    s: Stretcher;
    ok, error := init(*s, 2, ratio, pitch, sample_rate, preserve_formants, fft_size, reduce_imaging);
    if !ok return .[], .[], error;
    defer deinit(*s);

    count := output_frames(left.count, ratio);
    out_left := NewArray(count, float32);
    out_right := NewArray(count, float32);
    done := 0;
    in_left := left;
    in_right := right;
    while in_left.count {
        consumed := push(*s, in_left, in_right);
        advance(*in_left, consumed);
        advance(*in_right, consumed);
        done += pull(*s, from(out_left, done), from(out_right, done));
    }
    finish(*s);
    while done < count done += pull(*s, from(out_left, done), from(out_right, done));
    return out_left, out_right, "";
}

// How many frames `stretch` makes from `frames` frames.
output_frames :: (frames: int, ratio: float64) -> int {
    return cast(int) floor((cast(float64) frames) * ratio + 0.5);
} @UseResult

// The streaming form: push audio in, pull audio out, in blocks of any size. Audacity's StaffPadTimeAndPitch in push
// form. The result is the same as `stretch`, whatever the block sizes.
//
// `examples/streaming.jai` shows the loop. Allocates only in `init`, so `push` and `pull` are safe on an audio thread.
// Use a `Time_And_Pitch` directly for upstream's exact feed and retrieve interface.
Stretcher :: struct {
    core: Time_And_Pitch;
    channels: int;
    ratio: float64 = 1.0;
    pitch: float64 = 1.0;
    preserve_formants: bool;

    pass_through: bool; // no stretching wanted, so audio is copied, as Audacity does
    chunk: [2][] float32; // input waiting to make up a full feed
    discard_buffer: [] float32;
    chunk_fill: int;
    required: int; // input still to feed before asking the stretcher what it needs next
    discard: int; // output still to throw away to compensate for latency
    earlier_output: float64; // frames expected from input before the last ratio change
    frames_at_ratio: int; // input since then
    emitted: int;
    finishing: bool;
}

// The options are as for [stretch], with `channels` 1 or 2. It fails if they're out of range; [deinit] is safe either way.
init :: (s: *Stretcher, channels := 1, ratio: float64 = 1.0, pitch: float64 = 1.0, sample_rate := 44100, preserve_formants := false, fft_size := 0, reduce_imaging := true) -> ok: bool, error: string {
    s.* = .{};
    if sample_rate <= 0 return false, "sample_rate must be positive";
    if channels != 1 && channels != 2 return false, "channels must be 1 or 2";
    window := ifx fft_size then fft_size else default_fft_size(sample_rate, preserve_formants);
    error := check_ratios(window, ratio, pitch);
    if error return false, error;

    ok: bool;
    ok, error = init(*s.core, window, channels, BLOCK_FRAMES, reduce_imaging, ifx preserve_formants then sample_rate else 0);
    if !ok return false, error;

    s.channels = channels;
    s.preserve_formants = preserve_formants;
    s.chunk[0] = NewArray(BLOCK_FRAMES * 3, float32);
    s.chunk[1] = .{ BLOCK_FRAMES, s.chunk[0].data + BLOCK_FRAMES };
    s.discard_buffer = .{ BLOCK_FRAMES, s.chunk[0].data + 2 * BLOCK_FRAMES };
    s.chunk[0].count = BLOCK_FRAMES;

    s.ratio = ratio;
    s.pitch = pitch;
    // Upstream decides this when the stretcher is made: a pitch of exactly 1 needs no formant correction.
    s.core.shift_formants = preserve_formants && pitch != 1; // no NaN: check_ratios refuses it
    s.pass_through = is_pass_through(ratio, pitch);
    if !s.pass_through start_stretching(s);
    return true, "";
} @Opens

// Frees everything. Safe to call twice.
deinit :: (s: *Stretcher) {
    if s.chunk[0].data {
        push_allocator(s.core.allocator);
        free(s.chunk[0].data);
    }
    deinit(*s.core);
    s.* = .{};
}

// Changes the ratio and pitch while streaming, taking effect within about a hop. Audacity only changes pitch while
// playing; time changes work the same way here.
set_ratio :: (s: *Stretcher, ratio: float64, pitch: float64 = 1.0) -> ok: bool, error: string {
    error := check_ratios(s.core.fft_size, ratio, pitch);
    if error return false, error;
    s.earlier_output += (cast(float64) s.frames_at_ratio) * s.ratio;
    s.frames_at_ratio = 0;
    s.ratio = ratio;
    s.pitch = pitch;
    // Upstream's wrapper leaves formants off if the pitch started at 1, which reads as an oversight, so this doesn't.
    if pitch != 1 && s.preserve_formants s.core.shift_formants = true; // no NaN: check_ratios refuses it
    if s.pass_through {
        if is_pass_through(ratio, pitch) return true, "";
        // What's waiting was going to be copied, and now goes in as the first feed.
        s.pass_through = false;
        start_stretching(s);
        if s.chunk_fill {
            feed_chunk(s, s.chunk_fill);
        }
    } else {
        set_factors(*s.core, ratio, pitch);
    }
    return true, "";
}

// Takes input until output is ready to collect, and returns how many frames it took: it can be fewer than given, so
// `pull`, then push the rest. Pass `right` only for stereo.
push :: (s: *Stretcher, left: [] float32, right: [] float32 = .[]) -> consumed: int {
    assert(s.channels != 0, "init the Stretcher first");
    assert(s.channels == 1 || right.count == left.count);
    assert(!s.finishing, "push after finish");
    consumed := 0;
    while consumed < left.count {
        if s.pass_through {
            room := s.chunk[0].count - s.chunk_fill;
            if !room break;
            n := min(room, left.count - consumed);
            copy_in(s, left, right, consumed, n);
            s.chunk_fill += n;
            consumed += n;
            s.frames_at_ratio += n;
            continue;
        }

        if s.discard > 0 drop_output(s);
        if s.core.available_output > 0 {
            if pullable(s) > 0 break;
            // The stretcher has output the count doesn't let `pull` give: a change of factors lowered its latency,
            // so it ran ahead of its input. Waiting would stall push and pull both, so drop it, which keeps the
            // output aligned with the input. Upstream's wrapper never meets this, as it pulls by output count.
            s.discard += s.core.available_output;
            drop_output(s);
        }
        wanted := next_feed_size(s);
        n := min(wanted - s.chunk_fill, left.count - consumed);
        copy_in(s, left, right, consumed, n);
        s.chunk_fill += n;
        consumed += n;
        s.frames_at_ratio += n;
        if s.chunk_fill == wanted feed_chunk(s, wanted);
    }
    return consumed;
}

// Says no more input is coming, so that `pull` runs out the end of the audio. As in Audacity, zeros follow the input
// through the stretcher. `pull` then returns 0 once the full `input * ratio` frames have come out.
finish :: (s: *Stretcher) {
    s.finishing = true;
}

// Fills as much of `left` (and `right`, for stereo) as it can and returns how many frames that was. 0 means it needs
// more input, or after `finish`, that the output is complete.
pull :: (s: *Stretcher, left: [] float32, right: [] float32 = .[]) -> frames: int {
    assert(s.channels != 0, "init the Stretcher first");
    assert(s.channels == 1 || right.count >= left.count);
    wanted := min(left.count, pullable(s));
    if wanted <= 0 return 0;

    done := 0;
    while done < wanted {
        if s.pass_through {
            n := min(wanted - done, s.chunk_fill);
            if !n {
                if !s.finishing break;
                // A ratio just off 1 can make a frame or two more than went in.
                memset(left.data + done, 0, (wanted - done) * size_of(float32));
                if s.channels == 2 memset(right.data + done, 0, (wanted - done) * size_of(float32));
                done = wanted;
                break;
            }
            memcpy(left.data + done, s.chunk[0].data, n * size_of(float32));
            for i: 0..s.chunk_fill - n - 1 s.chunk[0][i] = s.chunk[0][i + n];
            if s.channels == 2 {
                memcpy(right.data + done, s.chunk[1].data, n * size_of(float32));
                for i: 0..s.chunk_fill - n - 1 s.chunk[1][i] = s.chunk[1][i + n];
            }
            s.chunk_fill -= n;
            done += n;
            continue;
        }

        if s.discard > 0 drop_output(s);
        available := s.core.available_output;
        if available > 0 && s.discard == 0 {
            n := min(available, wanted - done, BLOCK_FRAMES);
            view_left: [] float32 = .{ n, left.data + done };
            view_right: [] float32;
            if s.channels == 2 view_right = .{ n, right.data + done };
            retrieve(*s.core, view_left, view_right);
            done += n;
            continue;
        }
        if !s.finishing break;

        // The source has ended: it's silence from here on.
        size := next_feed_size(s);
        for ch: 0..s.channels - 1 memset(s.chunk[ch].data + s.chunk_fill, 0, (size - s.chunk_fill) * size_of(float32));
        feed_chunk(s, size);
    }
    s.emitted += done;
    return done;
}

// Forgets all audio, ready for a new stream with the same settings.
reset :: (s: *Stretcher) {
    reset(*s.core);
    s.chunk_fill = 0;
    s.required = 0;
    s.earlier_output = 0;
    s.frames_at_ratio = 0;
    s.emitted = 0;
    s.finishing = false;
    if !s.pass_through start_stretching(s);
}

// How many samples the stretcher must take in before it can give out the first one that lines up with the input.
latency_samples :: (s: *Stretcher) -> int {
    if s.pass_through return 0;
    return latency_samples(*s.core);
}

#scope_file

BLOCK_FRAMES :: 1024; // Audacity's maxBlockSize

advance :: (view: *[] float32, n: int) {
    view.data += n;
    view.count -= n;
}

from :: (view: [] float32, n: int) -> [] float32 {
    result := view;
    advance(*result, n);
    return result;
}

// Audacity's GetFftSize: about 93 ms, or half that with formant preservation, quantized to a power of two.
default_fft_size :: (sample_rate: int, preserve_formants: bool) -> int {
    SQRT2 :: 1.41421356237309504880;
    ratio := (cast(float64) sample_rate) / 44100;
    k := 0; // round(log2(ratio))
    while ratio >= SQRT2 && k < 8 {
        ratio /= 2;
        k += 1;
    }
    while ratio < 1 / SQRT2 && k > -6 {
        ratio *= 2;
        k -= 1;
    }
    return 1 << ((ifx preserve_formants then 11 else 12) + k);
}

check_ratios :: (fft_size: int, ratio: float64, pitch: float64) -> error: string {
    if !(ratio == ratio && ratio > 0 && ratio < FLOAT64_INFINITY) return "ratio must be positive and finite";
    // Below this, one feed makes more than four hops, which wrap around upstream's output buffer.
    if !(pitch == pitch && pitch >= 0.3 && pitch <= 4) return "pitch must be from 0.3 to 4";
    // Upstream's hops would reach zero, which divides by zero.
    combined := ratio * pitch;
    limit := (cast(float64) fft_size) / OVERLAP;
    if combined > limit || combined < 1 / limit return "ratio * pitch is out of range for this fft_size";
    if fft_size < 32 return "fft_size must be a power of two from 32 to 2^20";
    return "";
}

is_pass_through :: (ratio: float64, pitch: float64) -> bool {
    return abs(ratio - 1) < 1.0e-6 && pitch == 1;
}

start_stretching :: (s: *Stretcher) {
    set_factors(*s.core, s.ratio, s.pitch);
    s.discard = latency_samples_for_stretch_ratio(*s.core, cast(float32) (s.ratio * s.pitch));
}

// The next feed, which is what makes output independent of how the caller divides its blocks. Audacity asks the
// stretcher what it needs, then feeds exactly that in blocks of at most BLOCK_FRAMES.
next_feed_size :: (s: *Stretcher) -> int {
    if s.required == 0 {
        s.required = samples_to_next_hop(*s.core);
        // Lowering the hop size mid-stream can leave the stretcher asking for nothing while having nothing to give:
        // upstream's IllState, where Audacity plays silence until the pitch next changes. One more sample gets it going.
        if s.required <= 0 s.required = 1;
    }
    return min(s.required, BLOCK_FRAMES);
}

copy_in :: (s: *Stretcher, left: [] float32, right: [] float32, from: int, n: int) {
    memcpy(s.chunk[0].data + s.chunk_fill, left.data + from, n * size_of(float32));
    if s.channels == 2 memcpy(s.chunk[1].data + s.chunk_fill, right.data + from, n * size_of(float32));
}

feed_chunk :: (s: *Stretcher, n: int) {
    view_left: [] float32 = .{ n, s.chunk[0].data };
    view_right: [] float32;
    if s.channels == 2 view_right = .{ n, s.chunk[1].data };
    feed(*s.core, view_left, view_right);
    s.required = max(0, s.required - n);
    s.chunk_fill = 0;
    if s.discard > 0 drop_output(s);
}

// How many more frames `pull` may give: the input so far times the ratio, less what it gave.
pullable :: (s: *Stretcher) -> int {
    expected := s.earlier_output + (cast(float64) s.frames_at_ratio) * s.ratio;
    return (cast(int) floor(expected + 0.5)) - s.emitted;
}

drop_output :: (s: *Stretcher) {
    while s.discard > 0 && s.core.available_output > 0 {
        n := min(s.discard, s.core.available_output, BLOCK_FRAMES);
        view: [] float32 = .{ n, s.discard_buffer.data };
        // Mono: the one view. Stereo: both channels land in the same scratch, which nothing reads.
        view_right: [] float32;
        if s.channels == 2 view_right = view;
        retrieve(*s.core, view, view_right);
        s.discard -= n;
    }
}
