// midi: MIDI in pure Jai. MIDI 1.0 messages with running status and SysEx, Standard MIDI Files (formats 0, 1 and 2)
// with tempo maps, MIDI 2.0 Universal MIDI Packets with the spec's 1.0/2.0 translation and bit scaling, MPE zones and
// per-note expression, and note, frequency and velocity helpers. It needs no C library.
//
// ```jai
// parser: Midi_Parser;
// bytes := u8.[0x90, 60, 100, 64, 0]; // a Note On, then a second one through running status
// messages: [4] Midi_Message;
// count := parse(*parser, bytes, messages);
// assert(count == 2 && messages[1].kind == .NOTE_ON && messages[1].key == 64 && messages[1].velocity == 0);
// ```
//
// Memory: the message, UMP, MPE and helper procedures never allocate, lock or print, so they are safe on an audio
// thread; parsers work in buffers the caller gives them. Reading and writing Standard MIDI Files, and building a
// tempo map, allocate from `context.allocator` and say so. Names and error text are in temporary storage.
//
// The parts are loaded below, one file per area. See README.md for what's in each.

#import "Basic";
#import "Math";

MIDI_VERSION :: "0.1.0";

// This library's version, as text. Static.
midi_version :: () -> string {
    return MIDI_VERSION;
} @UseResult

#load "message.jai";
#load "smf.jai";
#load "ump.jai";
#load "translate.jai";
#load "mpe.jai";
#load "notes.jai";
