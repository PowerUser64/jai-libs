// A plugin for tests of latency reporting: a pure delay of one millisecond, rounded down to whole samples (48 at
// 48 kHz, 44 at 44.1 kHz), which it reports as its latency. So the reported latency and the measured delay are known
// independently of each other, in every format.
#import "Basic";
#import "Math";
#import "audio-plugin";

Delay :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.delay",
        name = "Delay",
        vendor = "jai-libs",
        version = "0.1.0",
        features = .["delay", "stereo"],
        vst2_id = "JlDy",
    };

    mix: float = 1; @Param(min=0,max=1)    // a parameter, so hosts and validators have one to move; 1 is all delayed

    ring: [2][] float;
    at: int;

    delay_for :: (sample_rate: float64) -> int { return cast(int) floor(sample_rate / 1000); }

    latency :: (d: *Delay, sample_rate: float64) -> int { return delay_for(sample_rate); }

    activate :: (using d: *Delay, sample_rate: float64, max_frames: int) {
        n := max(delay_for(sample_rate), 1);
        for * ring { it.* = NewArray(n, float); }
        at = 0;
    }

    deactivate :: (using d: *Delay) {
        for * ring { array_free(it.*); it.* = .[]; }
    }

    reset :: (using d: *Delay) {
        for ring memset(it.data, 0, it.count * size_of(float));
        at = 0;
    }

    process :: (using d: *Delay, block: *Process_Block) {
        n := ring[0].count;
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                x := block.inputs[ch][i];
                delayed := ring[ch][at];
                ring[ch][at] = x;
                block.outputs[ch][i] = mix * delayed + (1 - mix) * x;
            }
            at += 1;
            if at == n at = 0;
        }
    }
}

#insert #run export_plugin(Delay, .{formats = .[.CLAP, .VST3, .VST2, .AU, .LV2]});
