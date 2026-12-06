// A small polyphonic synthesizer: up to 16 voices of sine or saw, each with a linear attack and release, the oldest
// voice taken when a note needs one and none is free. Notes come as note events or MIDI, at their own samples.
#import "Basic";
#import "Math";
#import "audio-plugin";
#import "audio-plugin/gui";

Waveform :: enum s32 { SINE; SAW; }

MAX_VOICES :: 16;

Synth :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.synth",
        name = "Jai Synth",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "A small polyphonic synthesizer",
        url = "https://github.com/PowerUser64/jai-libs",
        kind = .INSTRUMENT,
        features = .["synthesizer", "stereo"],
        audio_inputs = 0,
        note_output = true,     // it reports each voice's end with NOTE_END
    };

    gain_db: float = -12;     @Param(name=Gain,min=-60,max=0,unit=dB)
    attack_ms: float = 5;     @Param(name=Attack,min=0,max=2000,unit=ms,digits=1)
    release_ms: float = 100;  @Param(name=Release,min=0,max=5000,unit=ms,digits=1)
    voices: s32 = 8;          @Param(name=Voices,min=1,max=16)
    waveform := Waveform.SINE; @Param

    voice: [MAX_VOICES] Voice;
    sample_rate: float64 = 48000;
    started: s64;             // counts note ons, to find the oldest voice
    ended: [MAX_VOICES * 2] Note;   // voices that ended in an event, reported at the start of the next stretch
    ended_count: int;

    // A layout of its own, rather than the generic editor: a title and the five controls in a row. Values are read
    // through the widgets, never the fields, which belong to the audio thread.
    EDITOR_SIZE :: int.[410, 150];
    editor :: (s: *Synth, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        fill_rect_l(ui, 0, 0, 410, 30, ui.theme.header);
        label(ui, 12, 11, "JAI SYNTH", ui.theme.accent);
        label(ui, 300, 11, "16 voices max", ui.theme.dim_text);
        x := 17.0;
        for string.["gain_db", "attack_ms", "release_ms", "voices", "waveform"] {
            knob(ui, it, x, 44);
            x += 78;
        }
    }

    activate :: (using s: *Synth, rate: float64, max_frames: int) {
        sample_rate = rate;
        reset(s);
    }

    reset :: (using s: *Synth) {
        for * voice it.* = .{};
        ended_count = 0;
    }

    event :: (using s: *Synth, e: *Event) {
        if e.kind == {
            case .NOTE_ON;  note_on(s, e.note);
            case .NOTE_OFF; note_off(s, e.note);
            case .NOTE_CHOKE;
                for * voice if it.active && matches(it, e.note) end_voice(s, it);
            case .MIDI;
                status := e.midi[0] & 0xF0;
                n := Note.{-1, 0, cast(s16) (e.midi[0] & 0x0F), cast(s16) e.midi[1], e.midi[2] / 127.0};
                if status == 0x90 && e.midi[2] > 0 note_on(s, n);
                else if status == 0x80 || status == 0x90 note_off(s, n);
        }
    }

    process :: (using s: *Synth, block: *Process_Block) {
        for 0..ended_count - 1 send_event(block, .{kind = .NOTE_END, note = ended[it]});
        ended_count = 0;

        amplitude := db_to_amplitude(gain_db);
        attack_step: float64 = ifx attack_ms > 0 then 1000.0 / (attack_ms * sample_rate) else 2.0;
        for i: 0..block.frames - 1 {
            sum: float64 = 0;
            for * v: voice {
                if !v.active continue;
                if v.releasing {
                    v.level -= v.release_step;
                    if v.level <= 0 {
                        v.active = false;
                        send_event(block, .{kind = .NOTE_END, note = v.note}, i);
                        continue;
                    }
                } else if v.level < 1 {
                    v.level = min(cast(float64) 1, v.level + attack_step);
                }
                wave := ifx waveform == .SINE then sin(TAU64 * v.phase) else 2 * v.phase - 1;
                sum += wave * v.level * v.note.velocity;
                v.phase += v.increment;
                if v.phase >= 1 v.phase -= 1;
            }
            out := cast(float) (sum * amplitude);
            for c: 0..block.outputs.count - 1 block.outputs[c][i] = out;
        }
    }
}

#insert #run export_plugin(Synth, .{formats = .[.CLAP, .VST3, .VST2, .AU, .LV2]});

Voice :: struct {
    active: bool;
    releasing: bool;
    note: Note;
    phase: float64;          // 0 to 1
    increment: float64;      // of phase per sample
    level: float64;          // the envelope, 0 to 1
    release_step: float64;
    order: s64;              // when it started
}

#scope_file

// The frequency of MIDI key `key`, with A4 (key 69) at 440 Hz in equal temperament.
key_frequency :: (key: int) -> float64 {
    return 440.0 * pow(2.0, (key - 69) / 12.0);
}

note_on :: (using s: *Synth, n: Note) {
    limit := clamp(cast(int) voices, 1, MAX_VOICES);
    free_voice: *Voice;
    oldest: *Voice;
    for * voice {
        if it_index >= limit break;
        if !it.active { free_voice = it; break; }
        if !oldest || it.order < oldest.order oldest = it;
    }
    v := free_voice;
    if !v {
        // No voice free: take the oldest, and say its note has ended.
        v = oldest;
        end_voice(s, v);
    }
    started += 1;
    v.* = .{active = true, note = n, increment = key_frequency(n.key) / sample_rate, order = started};
    if attack_ms <= 0 v.level = 1;
}

note_off :: (using s: *Synth, n: Note) {
    for * voice {
        if !it.active || it.releasing || !matches(it, n) continue;
        if release_ms <= 0 { end_voice(s, it); continue; }
        it.releasing = true;
        it.release_step = it.level * 1000.0 / (release_ms * sample_rate);
    }
}

matches :: (v: *Voice, n: Note) -> bool {
    if n.note_id >= 0 && v.note.note_id >= 0 return n.note_id == v.note.note_id;
    return (n.key < 0 || n.key == v.note.key) && (n.channel < 0 || n.channel == v.note.channel);
}

end_voice :: (using s: *Synth, v: *Voice) {
    v.active = false;
    if ended_count < ended.count { ended[ended_count] = v.note; ended_count += 1; }
}

