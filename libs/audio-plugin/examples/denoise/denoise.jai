// A noise suppressor for voice: RNNoise, through bindings/rnnoise, as a CLAP, VST3, VST 2 and Audio Unit plugin. Each
// channel of the stereo input gets its own denoiser. One parameter, Mix, blends the denoised signal with the input,
// delayed to line up with it.
//
// RNNoise works only at 48 kHz. At any other sample rate the plugin passes its input through unchanged and reports no
// latency, rather than resample: bindings/rnnoise/examples/resample.jai shows how to put bindings/soxr around it.
//
// Latency: RNNOISE_STREAM_LATENCY, 1440 samples (30 ms) at 48 kHz, reported through the core's `latency` procedure, so
// a host lines it up. Blocks of any size are fine; nothing is allocated on the audio thread.
#import "Basic";
#import "audio-plugin";
#import "rnnoise";
Rn :: #import "rnnoise"; // for its `reset`, which the struct's own hides

Denoise :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.denoise",
        name = "Jai Denoise",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "Removes noise from speech with RNNoise (48 kHz only)",
        url = "https://github.com/PowerUser64/jai-libs",
        features = .["restoration", "stereo"],
        vst2_id = "JlDn",
    };

    mix: float = 100; @Param(min=0,max=100,unit=%,digits=0,id=1)

    // The audio thread's own, made in activate.
    active_rate: bool; // false at any rate but 48 kHz: pass through
    denoisers: [2] Rnnoise_Denoiser;
    dry: [2][RNNOISE_STREAM_LATENCY] float32; // the input, waiting to meet its denoised self
    dry_at: int;
    dry_block: [2][] float32; // this block's delayed input, max_frames long

    latency :: (p: *Denoise, sample_rate: float64) -> int {
        return ifx sample_rate == RNNOISE_SAMPLE_RATE then RNNOISE_STREAM_LATENCY else 0;
    }

    activate :: (using p: *Denoise, sample_rate: float64, max_frames: int) {
        active_rate = sample_rate == RNNOISE_SAMPLE_RATE;
        if !active_rate return;
        for *denoisers {
            error: string;
            it.*, error = open_rnnoise();
            assert(!error, "denoise: %", error);
        }
        for *dry_block it.* = NewArray(max_frames, float32);
        clear(p);
    }

    deactivate :: (using p: *Denoise) {
        for *denoisers close(it);
        for *dry_block {
            array_free(it.*);
            it.* = .[];
        }
        active_rate = false;
    }

    reset :: (using p: *Denoise) {
        if !active_rate || !denoisers[0].handle return; // some hosts reset before activating
        for *denoisers Rn.reset(it);
        clear(p);
    }

    clear :: (using p: *Denoise) {
        for *dry memset(it.data, 0, size_of(type_of(it.*)));
        dry_at = 0;
    }

    process :: (using p: *Denoise, block: *Process_Block) {
        channels := min(block.outputs.count, block.inputs.count, denoisers.count);
        if !active_rate {
            for c: 0..channels - 1 if block.outputs[c].data != block.inputs[c].data {
                memcpy(block.outputs[c].data, block.inputs[c].data, block.frames * size_of(float32));
            }
            return;
        }
        wet := mix / 100;
        start := dry_at;
        for c: 0..channels - 1 {
            input := block.inputs[c];
            output := block.outputs[c];
            // The delayed input first: the output may be the same memory as the input.
            at := start;
            for i: 0..block.frames - 1 {
                dry_block[c][i] = dry[c][at];
                dry[c][at] = input[i];
                at += 1;
                if at == RNNOISE_STREAM_LATENCY at = 0;
            }
            dry_at = at;
            denoise(*denoisers[c], array_view(output, 0, block.frames), array_view(input, 0, block.frames));
            if wet < 1 for i: 0..block.frames - 1 output[i] = wet * output[i] + (1 - wet) * dry_block[c][i];
        }
    }
}

#insert #run export_plugin(Denoise, .{ formats = .[.CLAP, .VST3, .VST2, .AU] });
