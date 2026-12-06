// The smallest program using midi: parse a few bytes of MIDI and name the notes.
// Build from libs/midi: jaic examples/hello.jai -import_dir .. -exe .build/hello
#import "Basic";
#import "midi";

main :: () {
    print("midi %\n", midi_version());
    parser: Midi_Parser;
    // A Note On, a second through running status, a clock between bytes, and a Note On with velocity 0 (Note Off).
    for m: midi_messages(*parser, u8.[0x90, 60, 100, 64, 0xF8, 90, 60, 0]) {
        if is_note_on(m) print("note on  % (% Hz) velocity %\n", note_name(m.key), formatFloat(note_to_frequency(cast(float64) m.key), trailing_width = 2), m.velocity);
        else if is_note_off(m) print("note off %\n", note_name(m.key));
        else print("%\n", m.kind);
    }
}
