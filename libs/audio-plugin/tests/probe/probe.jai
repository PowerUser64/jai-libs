// A plugin for tests, which shows on its outputs what it was given and when:
// - output 0 is the `level` parameter, so a change shows at the sample it lands on;
// - output 1 is the key of the sounding note divided by 128, or 0, so notes and MIDI show where they land;
// - a note off is answered with a NOTE_END event at the same sample, sent from the next stretch, and a MIDI control
//   change is sent back unchanged the same way;
// - with AUDIO_PLUGIN_PROBE_ALLOCATE=1 in the environment when it activates, process allocates, which the audio
//   thread's allocator must stop (see allocate_switch.jai: no host or validator can reach it);
// - `spare` is a hidden, non-automatable parameter that does nothing, so each format's flags for those show.
#import "Basic";
#import "audio-plugin";
#load "allocate_switch.jai";

Probe_Mode :: enum s32 { CLEAN; WARM; HARD_CLIP; }

Probe :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.probe",
        name = "Probe",
        vendor = "jai-libs",
        version = "0.1.0",
        kind = .INSTRUMENT,
        features = .["stereo"],
        note_output = true,
        audio_inputs = 0,
    };

    level: float64 = 0.5;      @Param(min=-1,max=1,digits=3)
    mode := Probe_Mode.WARM;   @Param
    steps: s32 = 3;            @Param(min=0,max=10,unit=steps)
    enabled := true;           @Param
    spare := false;            @Param(hidden,no_automation)

    allocate: bool;         // not a parameter: from the environment, at activation
    key: float;
    ended: Plugin_Note;     // a note that ended, to report at the start of the next stretch
    has_ended: bool;
    echo: [3] u8;           // a MIDI control change, to send back at the start of the next stretch
    has_echo: bool;

    activate :: (using probe: *Probe, sample_rate: float64, max_frames: int) {
        allocate = probe_allocation_requested();
    }

    process :: (using probe: *Probe, block: *Process_Block) {
        if allocate {
            p := New(int);
            free(p);
        }
        if has_echo {
            // A control change comes back unchanged, at its own sample.
            send_event(block, .{kind = .MIDI, midi = echo});
            has_echo = false;
        }
        if has_ended {
            // A stretch starts at the event that made it, so time 0 here is the note off's own sample.
            send_event(block, .{kind = .NOTE_END, note = ended});
            has_ended = false;
        }
        for i: 0..block.frames - 1 {
            block.outputs[0][i] = cast(float) level;
            block.outputs[1][i] = key;
        }
    }

    event :: (using probe: *Probe, block_event: *Plugin_Event) {
        e := block_event;
        if e.kind == {
            case .NOTE_ON;  key = e.note.key / 128.0;
            case .NOTE_OFF;
                key = 0;
                ended = e.note;
                has_ended = true;
            case .MIDI;
                status := e.midi[0] & 0xF0;
                if status == 0x90 && e.midi[2] > 0 key = e.midi[1] / 128.0;
                else if status == 0x80 || status == 0x90 key = 0;
                else if status == 0xB0 echo, has_echo = e.midi, true;
        }
    }
}

#insert #run export_plugin(Probe, .{formats = .[.CLAP, .VST3, .AU, .LV2]});
