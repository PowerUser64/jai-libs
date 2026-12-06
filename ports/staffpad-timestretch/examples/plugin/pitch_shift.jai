// SPDX-License-Identifier: GPL-2.0-or-later
// A real-time pitch shifter: StaffPad's phase vocoder from Audacity, through this folder's port, as a CLAP, VST3, VST 2
// and Audio Unit plugin built with libs/audio-plugin. Pitch in semitones and cents, with Audacity's formant
// preservation and imaging reduction as switches.
//
// This file is a derivative of the GPL port, so it's GPL-2.0-or-later, and so is every plugin built from it: see
// README.md beside it, ../../LICENSE and ../../NOTICE.
//
// How it keeps pace. The port's Stretcher gives output aligned with its input (it drops its own start-up delay), but in
// bursts, a hop at a time, so the output it has lags the input it was given by a varying amount. That lag is at most
// [max_lag]: the alignment dropped at the highest pitch, plus a hop, plus a margin. The plugin plays the Stretcher's
// output back through a FIFO exactly that many samples late, and reports that as its latency, so a host compensates
// and the delay through the plugin is constant whatever the pitch. At 0 semitones from the start, the Stretcher copies,
// so the output is the input exactly, that many samples later.
#import "Basic";
#import "Math";
#import "audio-plugin";
Stretch :: #import "staffpad-timestretch";

Pitch_Shift :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.staffpad-timestretch.pitch-shift",
        name = "Jai Pitch Shift",
        vendor = "jai-libs",
        version = "0.1.0",
        description = "Pitch shifting with StaffPad's phase vocoder, from Audacity (GPL-2.0-or-later)",
        url = "https://github.com/PowerUser64/jai-libs",
        features = .["pitch-shifter", "stereo"],
        vst2_id = "JlPs",
    };

    semitones: s32 = 0;         @Param(min=-12,max=12,unit=st,id=1)
    cents: float = 0;           @Param(min=-100,max=100,unit=ct,digits=1,id=2)
    formants := false;          @Param(name=Preserve_Formants,id=3)
    reduce_imaging := true;     @Param(name=Reduce_Imaging,id=4)

    // The audio thread's own, made in activate.
    stretcher: Stretch.Stretcher;
    pitch: float64 = 1;         // what the Stretcher was last given
    delay: int;                 // the latency: output sample t is the Stretcher's output t - delay
    fifo: [2][] float32;        // the Stretcher's output, waiting to be played
    mask: int;
    pulled: int;                // output frames taken from the Stretcher since activate or reset
    played: int;                // output frames written to the host since then
    underruns: int;             // samples the FIFO didn't have, which max_lag is there to prevent

    latency :: (p: *Pitch_Shift, sample_rate: float64) -> int { return max_lag(window_for(sample_rate)); }

    activate :: (using p: *Pitch_Shift, sample_rate: float64, max_frames: int) {
        window := window_for(sample_rate);
        delay = max_lag(window);
        pitch = pitch_factor(p);
        // Formants on from the start, so the switch can turn the shifter on and off later without allocating.
        ok, error := Stretch.init(*stretcher, 2, 1.0, pitch, cast(int) floor(sample_rate + 0.5), preserve_formants = true, fft_size = window, reduce_imaging = reduce_imaging);
        assert(ok, "pitch shift: %", error);
        apply_switches(p);
        size := 1;
        while size < delay + max_frames + 1 size *= 2;
        for * fifo it.* = NewArray(size, float32);
        mask = size - 1;
        pulled, played, underruns = 0, 0, 0;
    }

    deactivate :: (using p: *Pitch_Shift) {
        Stretch.deinit(*stretcher);
        for * fifo { array_free(it.*); it.* = .[]; }
    }

    reset :: (using p: *Pitch_Shift) {
        if !fifo[0].count return;   // not active: some hosts reset before initializing
        Stretch.reset(*stretcher);
        for fifo memset(it.data, 0, it.count * size_of(float32));
        pulled, played = 0, 0;
    }

    process :: (using p: *Pitch_Shift, block: *Process_Block) {
        if !fifo[0].count return;   // the core only processes while active; this is a guard
        // Parameter changes split the block, so they take effect at their own sample.
        wanted := pitch_factor(p);
        if wanted != pitch {
            Stretch.set_ratio(*stretcher, 1.0, wanted);
            pitch = wanted;
        }
        apply_switches(p);

        // All the input first: an output channel may be the same memory as an input.
        left: [] float32 = block.inputs[0];
        right: [] float32 = ifx block.inputs.count > 1 then block.inputs[1] else block.inputs[0];
        while left.count {
            consumed := Stretch.push(*stretcher, left, right);
            left.data += consumed; left.count -= consumed;
            right.data += consumed; right.count -= consumed;
            // The Stretcher always takes input or gives output; never spin on the audio thread if it doesn't.
            if !drain(p) && !consumed break;
        }

        for i: 0..block.frames - 1 {
            at := played - delay;
            l, r: float32;
            if at >= pulled underruns += 1;
            else if at >= 0 { l = fifo[0][at & mask]; r = fifo[1][at & mask]; }
            block.outputs[0][i] = l;
            if block.outputs.count > 1 block.outputs[1][i] = r;
            played += 1;
        }
    }

    // Takes everything the Stretcher has into the FIFO, in pieces that don't cross its end.
    drain :: (using p: *Pitch_Shift) -> took: int {
        took := 0;
        while true {
            start := pulled & mask;
            room := fifo[0].count - start;
            n := Stretch.pull(*stretcher, .{room, fifo[0].data + start}, .{room, fifo[1].data + start});
            if !n break;
            pulled += n;
            took += n;
        }
        return took;
    }

    apply_switches :: (using p: *Pitch_Shift) {
        stretcher.core.shift_formants = formants && pitch != 1;
        stretcher.core.reduce_imaging = reduce_imaging;
    }
}

// Semitones and cents as a frequency factor: 2^((semitones + cents / 100) / 12). Exactly 1 at 0 and 0.
pitch_factor :: (p: *Pitch_Shift) -> float64 {
    return pow(2.0, (cast(float64) p.semitones + cast(float64) p.cents / 100) / 12);
}

// The highest factor the parameters reach: 13 semitones up.
MAX_PITCH :: 2.11892618745262; // 2^(13/12)

// Audacity's window for a sample rate, as the port picks it without formant preservation: 4096 at 44.1 and 48 kHz,
// 8192 at 88.2 and 96 kHz, a power of two from about 93 ms. Formant preservation would halve it; the plugin keeps the
// full window either way, so that the switch doesn't change the latency.
window_for :: (sample_rate: float64) -> int {
    SQRT2 :: 1.41421356237309504880;
    ratio := sample_rate / 44100;
    k := 0;
    while ratio >= SQRT2 && k < 8 { ratio /= 2; k += 1; }
    while ratio < 1 / SQRT2 && k > -6 { ratio *= 2; k -= 1; }
    return 1 << (12 + k);
}

// The most the Stretcher's output can lag its input with this window, for any pitch the parameters reach and any
// changes between them: the output it drops at MAX_PITCH to align itself, which is upstream's
// latency_samples_for_stretch_ratio of (window - window / 4 + 3) * (pitch * 2/3 + 1/3), plus the hop it waits for,
// window / 4, plus window / 16 for the rounding of hop sizes. tests/plugin.jai checks it against the lag measured.
max_lag :: (window: int) -> int {
    core_latency := cast(float64) (window - window / 4 + 3);
    return cast(int) ceil(core_latency * (MAX_PITCH * 2.0 / 3.0 + 1.0 / 3.0)) + window / 4 + window / 16;
}

#insert #run export_plugin(Pitch_Shift, .{formats = .[.CLAP, .VST3, .VST2, .AU]});
