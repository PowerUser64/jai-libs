// Writes a short melody as a format 1 Standard MIDI File: a tempo track, then a melody and a bass line, with a tempo
// change halfway through. Then reads it back and prints how long it lasts.
// Build from libs/midi:  jaic examples/write_melody.jai -import_dir .. -exe .build/write_melody
// Run:                   .build/write_melody [out.mid]        (default: .build/melody.mid)
#import "Basic";
#import "File";
#import "midi";

main :: () {
    args := get_command_line_arguments();
    path := ifx args.count > 1 then args[1] else tprint("%../.build/melody.mid", #filepath);
    if args.count <= 1 make_directory_if_it_does_not_exist(tprint("%../.build", #filepath));

    Q :: 480; // ticks per quarter note
    smf := make_smf(.FORMAT_1, Q);
    defer free_smf(*smf);

    tempo := add_track(*smf);
    add(tempo, smf_text_event(0, .TRACK_NAME, "Ode"));
    add(tempo, smf_time_signature_event(0, 4, 4));
    add(tempo, smf_key_signature_event(0, 0));
    add(tempo, smf_tempo_event(0, smf_tempo_from_bpm(100)));
    add(tempo, smf_tempo_event(8 * Q, smf_tempo_from_bpm(80))); // slower for the second phrase

    melody := add_track(*smf);
    add(melody, smf_text_event(0, .TRACK_NAME, "Melody"));
    add(melody, smf_midi_event(0, midi_program_change(0, 0))); // acoustic grand piano
    NOTES :: string.["E4", "E4", "F4", "G4", "G4", "F4", "E4", "D4", "C4", "C4", "D4", "E4", "E4", "D4", "D4"];
    EIGHTHS :: int.[2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 1, 4]; // how long each note is
    tick := 0;
    for NOTES {
        key, ok := parse_note_name(it);
        assert(ok);
        length := EIGHTHS[it_index] * Q / 2;
        // Louder on the first beat of each bar, through a soft velocity curve.
        velocity := apply_velocity_curve(.{ exponent = 0.8 }, ifx tick % (4 * Q) == 0 then 100 else 80);
        add_note(melody, tick, length - Q / 16, 0, key, velocity);
        tick += length;
    }

    bass := add_track(*smf);
    add(bass, smf_text_event(0, .TRACK_NAME, "Bass"));
    add(bass, smf_midi_event(0, midi_program_change(1, 32))); // acoustic bass
    for bar: 0..3 {
        root := ifx bar % 2 == 0 then "C3" else "G2";
        key, _ := parse_note_name(root);
        add_note(bass, bar * 4 * Q, 4 * Q - Q / 8, 1, key, 90);
    }

    error := save_smf(smf, path);
    if error.kind != .NONE {
        print("%\n", error_text(error));
        exit(1);
    }

    // Read it back and time it.
    back, read_error := load_smf(path);
    defer free_smf(*back);
    if read_error.kind != .NONE {
        print("%\n", error_text(read_error));
        exit(1);
    }
    map := make_tempo_map(back);
    defer free_tempo_map(*map);
    last: s64 = 0;
    for track: back.tracks for track.events last = max(last, it.tick);
    print("wrote % : % tracks, % ticks, % seconds\n", path, back.tracks.count, last, formatFloat(ticks_to_seconds(map, cast(float64) last), trailing_width = 3, zero_removal = .NO));
}
