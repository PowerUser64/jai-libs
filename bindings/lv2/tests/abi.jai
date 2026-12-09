// The binding's layout, enums, constants and URIs against a C compiler's reading of the same headers.
// tests/abi/reference.txt is what tests/abi/abi_dump.c printed with gcc on Linux x64 (and the same with clang there, and
// with zig cc for aarch64 Linux, x86_64 Windows and both macOS); tools/check_abi.jai checks it against each platform's own
// C compiler in CI. Regenerate both halves with tools/make_abi_check.jai.
#import "Basic";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "lv2";
#load "abi/dump.jai";

layout_and_constants_match_c :: (t: *Test) {
    push_allocator(temp);
    reference, ok := read_entire_file(tprint("%abi/reference.txt", #filepath));
    require(ok, "can't read abi/reference.txt");
    want := split(replace(reference, "\r\n", "\n"), "\n");
    got := split(abi_dump(), "\n");
    // What the headers have: 48 structs and their fields, 9 enums, 436 URIs, ...
    expect(want.count > 700, tprint("the reference has only % lines", want.count));
    expect_equal(got.count, want.count);
    shown := 0;
    for i: 0..min(got.count, want.count) - 1 {
        if got[i] == want[i] continue;
        if shown < 20 log(t, "line %: binding has \"%\", C has \"%\"", i + 1, got[i], want[i]);
        shown += 1;
    }
    expect_equal(shown, 0, "lines differing from C");
} @test

// The table could be wrong by construction: a few rows against values known without it, from the LV2 specification's
// own documents (lv2plug.in/ns) and the C ABI.
reference_holds_known_values :: (t: *Test) {
    push_allocator(temp);
    reference, ok := read_entire_file(tprint("%abi/reference.txt", #filepath));
    require(ok);
    // An atom header is two u32s; an event adds an int64 or double time before it; a descriptor is a pointer and seven
    // procedure pointers.
    expect(contains(reference, "\nstruct Atom size 8 align 4\n"));
    expect(contains(reference, "\nstruct Atom_Event size 16 align 8\n"));
    expect(contains(reference, "\nstruct Descriptor size 64 align 8\n"));
    expect(contains(reference, "\nstring ATOM__Sequence http://lv2plug.in/ns/ext/atom#Sequence\n"));
    expect(contains(reference, "\nstring MIDI__MidiEvent http://lv2plug.in/ns/ext/midi#MidiEvent\n"));
    expect(contains(reference, "\nstring UI__X11UI http://lv2plug.in/ns/extensions/ui#X11UI\n"));
    expect(contains(reference, "\nenum Midi_Message_Type #2 144\n"));     // note on, 0x90
    expect(contains(reference, "\nconst UI_INVALID_PORT_INDEX 4294967295\n"));
} @test
