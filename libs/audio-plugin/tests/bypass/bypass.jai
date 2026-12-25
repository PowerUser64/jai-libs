// A plugin for tests of what the core does around a plugin: its own bypass, offline rendering and the host's name.
// - The sound is half the input, one millisecond late (floor(rate / 1000) samples: 48 at 48 kHz), which it reports as
//   its latency. So the core's bypass, the input as late as that, is told apart from it, and its fade is known.
// - A note on comes back a fifth higher, from the hook; bypassed, the core passes it on as it came.
// - With `allocate` on, `process` allocates, which the core allows only while the host renders offline.
// - What its blocks say is kept in `seen`, which `bypass_test_seen` gives the test, as the formats show none of it.
#import "Basic";
#import "Math";
#import "audio-plugin";

Seen :: struct {
    blocks: int;            // process calls
    resets: int;
    offline: bool;          // what the last block said
    bypassed: bool;
    allocations: s64;       // the core's count for the instance, at the last block
    format: [16] u8;        // the host, as the last block named it, ending in a zero
    name: [64] u8;
    version: [16] u8;
}

seen: Seen;

#program_export "bypass_test_seen"
bypass_test_seen :: () -> *Seen #c_call { return *seen; }

Bypass :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.bypass",
        name = "Bypass",
        vendor = "jai-libs",
        version = "0.1.0",
        note_input = true,
        note_output = true,
        features = .["utility", "stereo"],
    };

    bypass := false;    @Param(bypass)
    allocate := false;  @Param(hidden)

    ring: [2][] float;
    at: int;

    delay_for :: (sample_rate: float64) -> int { return cast(int) floor(sample_rate / 1000); }

    latency :: (b: *Bypass, sample_rate: float64) -> int { return delay_for(sample_rate); }

    activate :: (using b: *Bypass, sample_rate: float64, max_frames: int) {
        n := max(delay_for(sample_rate), 1);
        for * ring { it.* = NewArray(n, float); }
        at = 0;
    }

    deactivate :: (using b: *Bypass) {
        for * ring { array_free(it.*); it.* = .[]; }
    }

    reset :: (using b: *Bypass) {
        for ring memset(it.data, 0, it.count * size_of(float));
        at = 0;
        seen.resets += 1;
    }

    event :: (b: *Bypass, e: *Plugin_Event, block: *Process_Block) {
        if e.kind == .NOTE_ON {
            fifth := e.*;
            fifth.note.key += 7;
            send_event(block, fifth);
        }
    }

    process :: (using b: *Bypass, block: *Process_Block) {
        seen.blocks += 1;
        seen.offline = block.offline;
        seen.bypassed = block.bypassed;
        seen.allocations = block.instance.audio_allocations;
        keep(seen.format, block.host.format);
        keep(seen.name, block.host.name);
        keep(seen.version, block.host.version);
        if allocate {
            scratch := NewArray(16, float);
            array_free(scratch);
            seen.allocations = block.instance.audio_allocations;
        }
        n := ring[0].count;
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                x := block.inputs[ch][i];
                block.outputs[ch][i] = 0.5 * ring[ch][at];
                ring[ch][at] = x;
            }
            at += 1;
            if at == n at = 0;
        }
    }
}

keep :: (into: [] u8, text: string) {
    n := min(text.count, into.count - 1);
    memcpy(into.data, text.data, n);
    into[n] = 0;
}

#insert #run export_plugin(Bypass, .{formats = .[.CLAP, .VST3, .AU, .LV2]});
