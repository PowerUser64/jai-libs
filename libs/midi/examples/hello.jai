// The smallest program using midi. Build from libs/midi: jaic examples/hello.jai -import_dir .. -exe .build/hello
#import "Basic";
#import "midi";

main :: () {
    print("midi %\n", midi_version());
    parser: Midi_Parser;
    for m: midi_messages(*parser, u8.[0x90, 60, 100, 64, 0, 0xF8, 0x80, 60, 0]) print("%\n", m);
}
