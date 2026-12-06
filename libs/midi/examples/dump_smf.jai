// Prints every event of a Standard MIDI File in time order, with its track, tick and time in seconds.
// Build from libs/midi:  jaic examples/dump_smf.jai -import_dir .. -exe .build/dump_smf
// Run:                   .build/dump_smf song.mid       (with no argument, it dumps tests/fixtures/format1.mid)
#import "Basic";
#import "midi";

main :: () {
    args := get_command_line_arguments();
    path := ifx args.count > 1 then args[1] else tprint("%../tests/fixtures/format1.mid", #filepath);

    smf, error := load_smf(path);
    defer free_smf(*smf);
    if error.kind != .NONE {
        print("%: %\n", path, error_text(error));
        exit(1);
    }
    if is_smpte(smf.division) {
        print("% : format %, % tracks, % frames per second x % ticks\n", path, cast(int) smf.format, smf.tracks.count, smf.division.frames_per_second, smf.division.ticks_per_frame);
    } else {
        print("% : format %, % tracks, % ticks per quarter note\n", path, cast(int) smf.format, smf.tracks.count, smf.division.ticks_per_quarter);
    }

    // Format 2 tracks are separate patterns with their own tempos; the others share the first track's tempo map.
    maps: [..] Smf_Tempo_Map;
    for 0..smf.tracks.count - 1 array_add(*maps, make_tempo_map(smf, ifx smf.format == .FORMAT_2 then it else -1));
    defer {
        for *maps free_tempo_map(it);
        array_free(maps);
    }

    merged := merge_tracks(smf);
    defer array_free(merged);
    for merged {
        seconds := ticks_to_seconds(maps[it.track], cast(float64) it.tick);
        print("track %  tick %  %s  %\n", it.track, formatInt(it.tick, minimum_digits = 6, padding = #char " "), formatFloat(seconds, width = 9, trailing_width = 4, zero_removal = .NO), describe_event(it.event));
    }
}

describe_event :: (e: Smf_Event) -> string {
    if e.kind == {
        case .SYSEX; return tprint("SysEx, % bytes", e.message.sysex.count);
        case .SYSEX_ESCAPE; return tprint("escaped bytes, %", e.data.count);
        case .META;
            if e.meta == {
                case .TEMPO; return tprint("tempo % us per quarter (% bpm)", e.tempo, formatFloat(60_000_000.0 / cast(float64) e.tempo, trailing_width = 2, zero_removal = .NO));
                case .TIME_SIGNATURE; return tprint("time signature %/%", e.time_signature.numerator, denominator(e.time_signature));
                case .KEY_SIGNATURE; return tprint("key signature % sharps%", e.key_signature.sharps, ifx e.key_signature.minor then ", minor" else "");
            }
            if e.meta >= .TEXT && e.meta <= .DEVICE_NAME return tprint("% \"%\"", e.meta, meta_text(e));
            return tprint("meta %", e.meta);
    }
    m := e.message;
    channel := m.channel + 1;
    if m.kind == {
        case .NOTE_ON; return tprint("ch % note on  % (%) velocity %", channel, m.key, note_name(m.key), m.velocity);
        case .NOTE_OFF; return tprint("ch % note off % (%) velocity %", channel, m.key, note_name(m.key), m.velocity);
        case .CONTROL_CHANGE; return tprint("ch % control % = %", channel, m.controller, m.value);
        case .PROGRAM_CHANGE; return tprint("ch % program %", channel, m.program);
        case .PITCH_BEND; return tprint("ch % pitch bend %", channel, m.bend);
        case .CHANNEL_PRESSURE; return tprint("ch % pressure %", channel, m.pressure);
        case .POLY_PRESSURE; return tprint("ch % pressure % on %", channel, m.pressure, note_name(m.key));
    }
    return tprint("ch % %", channel, m.kind);
}
