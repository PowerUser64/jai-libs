// A small polyphonic synthesizer: up to 16 voices of sine or band-limited (PolyBLEP) saw, from dsp, each with a lowpass filter, a linear
// attack and release, the oldest voice taken when a note needs one and none is free. Notes come as note events or MIDI, at their own samples.
// A host that can may modulate Gain and Cutoff for each note by itself: see modulation.jai.
#import "Basic";
#import "Math";
#import "audio-plugin";
#import "audio-plugin/gui";
#import "dsp";

Waveform :: enum s32 { SINE; SAW; }

MAX_VOICES :: 16;
OPEN :: 136.0;      // the highest cutoff, above what can be heard: the filter changes nothing there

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

    gain_db: float = -12;     @Param(name=Gain,min=-60,max=0,unit=dB,per_voice)
    attack_ms: float = 5;     @Param(name=Attack,min=0,max=2000,unit=ms,digits=1)
    release_ms: float = 100;  @Param(name=Release,min=0,max=5000,unit=ms,digits=1)
    voices: s32 = 8;          @Param(name=Voices,min=1,max=16)
    waveform := Waveform.SINE; @Param
    // In keys, 69 being 440 Hz, so that an LFO moves it by as many semitones everywhere. At its end the filter is open.
    cutoff: float = OPEN;     @Param(name=Cutoff,min=24,max=136,unit=key,digits=1,per_voice)

    voice: [MAX_VOICES] Voice;
    sample_rate: float64 = 48000;
    started: s64;             // counts note ons, to find the oldest voice
    ended: [MAX_VOICES * 2] Plugin_Note;    // voices that ended in an event, reported at the start of the next stretch
    ended_count: int;

    // A layout of its own, rather than the generic editor: a title and the six controls in a row. Values are read
    // through the widgets, never the fields, which belong to the audio thread. Every knob takes a typed value: a
    // Ctrl-click (Command-click on macOS) or a double click on its value opens the box, Enter sets it.
    EDITOR_SIZE :: int.[488, 150];
    editor :: (s: *Synth, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        fill_rect_l(ui, 0, 0, 488, 30, ui.theme.header);
        label(ui, 12, 11, "JAI SYNTH", ui.theme.accent);
        label(ui, 378, 11, "16 voices max", ui.theme.dim_text);
        x := 17.0;
        for string.["gain_db", "attack_ms", "release_ms", "voices", "waveform"] {
            knob(ui, it, x, 44);
            x += 78;
        }
        // Cutoff is drawn from art: a filmstrip of 48 frames (art/knob.png, from art/make_knob.py), made at twice its
        // size so it's sharp at 200%, and decoded when the plugin is built. Its name and value go around it as a knob's do.
        art := KNOB_ART;
        cutoff := param_index(ui, "cutoff");
        y := 44.0;
        label_centered(ui, x + 28, y, "Cutoff", ui.theme.text);
        image_knob(ui, cutoff, *art, KNOB_FRAMES, x + 6, y + 20);                 // 44 x 44, centred where a knob's 56 x 56 would be
        if !param_control_overlay(ui, cutoff, x - 14, y + 71, 84)
            label_centered(ui, x + 28, y + 74, param_to_text(ui.params[cutoff], ui.host.value(ui.host.data, cutoff)), ui.theme.dim_text);
    }
    KNOB_ART :: #run load_image_file(tprint("%art/knob.png", #filepath), density = 2);
    KNOB_FRAMES :: 48;

    activate :: (using s: *Synth, rate: float64, max_frames: int) {
        sample_rate = rate;
        reset(s);
    }

    reset :: (using s: *Synth) {
        for * voice it.* = .{};
        ended_count = 0;
    }

    voice_count :: (s: *Synth) -> count: int, capacity: int { return s.voices, MAX_VOICES; }

    event :: (using s: *Synth, e: *Plugin_Event) {
        if e.kind == {
            case .NOTE_ON;  note_on(s, e.note);
            case .NOTE_OFF; note_off(s, e.note);
            case .NOTE_CHOKE;
                for * voice if it.active && matches(it, e.note) end_voice(s, it);
            case .PARAM_MOD;
                for * voice if it.active && matches(it, e.note) set_voice_offset(*it.modulation, e);
            case .MIDI;
                status := e.midi[0] & 0xF0;
                n := Plugin_Note.{-1, 0, cast(s16) (e.midi[0] & 0x0F), cast(s16) e.midi[1], e.midi[2] / 127.0};
                if status == 0x90 && e.midi[2] > 0 note_on(s, n);
                else if status == 0x80 || status == 0x90 note_off(s, n);
        }
    }

    process :: (using s: *Synth, block: *Process_Block) {
        for 0..ended_count - 1 report_end(s, block, ended[it]);
        ended_count = 0;

        for * v: voice {
            if !v.active continue;
            v.amplitude = db_to_amplitude(voice_value(block, *v.modulation, "gain_db"));
            key := voice_value(block, *v.modulation, "cutoff");
            if key == v.cutoff continue;
            v.cutoff = key;
            set_cutoff(*v.filter, key_frequency(key));
        }
        attack_step: float64 = ifx attack_ms > 0 then 1000.0 / (attack_ms * sample_rate) else 2.0;
        for i: 0..block.frames - 1 {
            sum: float64 = 0;
            for * v: voice {
                if !v.active continue;
                if v.releasing {
                    v.level -= v.release_step;
                    if v.level <= 0 {
                        v.active = false;
                        report_end(s, block, v.note, i);
                        continue;
                    }
                } else if v.level < 1 {
                    v.level = min(cast(float64) 1, v.level + attack_step);
                }
                set_waveform(*v.osc, ifx waveform == .SINE then Dsp_Waveform.SINE else .SAW);
                sample := tick(*v.osc);
                filtered := tick(*v.filter, sample);
                if v.cutoff < OPEN sample = filtered;
                sum += sample * v.level * v.note.velocity * v.amplitude;
            }
            out := cast(float) sum;
            for c: 0..block.outputs.count - 1 block.outputs[c][i] = out;
        }
    }
}

#insert #run export_plugin(Synth, .{formats = .[.CLAP, .VST3, .AU, .LV2]});

Voice :: struct {
    active: bool;
    releasing: bool;
    note: Plugin_Note;
    osc: Poly_Blep_Oscillator(float64);
    level: float64;          // the envelope, 0 to 1
    release_step: float64;
    order: s64;              // when it started
    filter: Svf(float64);
    cutoff: float64 = -1;    // the key that the filter was last set to
    amplitude: float64;
    modulation: Voice_Modulation;   // what the host gave this note for itself, which goes with the voice
}

#scope_file

// The frequency of MIDI key `key`, with A4 (key 69) at 440 Hz in equal temperament.
key_frequency :: (key: float64) -> float64 {
    return 440.0 * pow(2.0, (key - 69) / 12.0);
}

note_on :: (using s: *Synth, n: Plugin_Note) {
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
    v.* = .{active = true, note = n, order = started};
    init(*v.osc, sample_rate, key_frequency(n.key));
    init(*v.filter, .LOWPASS, key_frequency(OPEN), sample_rate);
    if attack_ms <= 0 v.level = 1;
}

note_off :: (using s: *Synth, n: Plugin_Note) {
    for * voice {
        if !it.active || it.releasing || !matches(it, n) continue;
        if release_ms <= 0 { end_voice(s, it); continue; }
        it.releasing = true;
        it.release_step = it.level * 1000.0 / (release_ms * sample_rate);
    }
}

// Tells the host that a note has ended, unless one just like it has started since: the host would end that one's modulation.
report_end :: (using s: *Synth, block: *Process_Block, n: Plugin_Note, time := 0) {
    for * voice if it.active && it.note.note_id == n.note_id && it.note.port == n.port && it.note.channel == n.channel && it.note.key == n.key return;
    send_event(block, .{kind = .NOTE_END, note = n}, time);
}

matches :: (v: *Voice, n: Plugin_Note) -> bool {
    if n.note_id >= 0 && v.note.note_id >= 0 return n.note_id == v.note.note_id;
    return (n.key < 0 || n.key == v.note.key) && (n.channel < 0 || n.channel == v.note.channel);
}

end_voice :: (using s: *Synth, v: *Voice) {
    v.active = false;
    if ended_count < ended.count { ended[ended_count] = v.note; ended_count += 1; }
}

