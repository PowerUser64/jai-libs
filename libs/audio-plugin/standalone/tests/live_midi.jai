// Live MIDI input (standalone/midi_input.jai and its backends), without devices: the ALSA and WinMM layouts against
// their C headers, ALSA events that alsa-lib's own encoder made decoded back to MIDI, the parser behind each input,
// times placed on samples, a full queue, inputs chosen and lost and found again through a model backend, and events
// reaching a plugin at their samples with no allocation on the audio thread.
//
// Known values, worked out apart from this code:
// - tests/midi/alsa_layout.txt is what tests/midi/alsa_layout.c printed, compiled against alsa-lib 1.2.16's headers
//   (conda-forge) and linked with its libasound: the layout, the constants, and sequencer events made by
//   snd_midi_event_encode_byte from the MIDI bytes on each FIXTURE line, dumped raw. The MIDI bytes each decodes back
//   to are written out below by hand, from the MIDI 1.0 specification.
// - tests/midi/winmm_layout.c holds MIDIHDR's and MIDIINCAPSW's offsets as static asserts, which pass with
//   mingw-w64 12.0.0's headers (clang --target=x86_64-w64-mingw32 -fsyntax-only).
// - Frames: an event t ns before the callback's start lands at floor((span - t) * rate / 1e9), span being the
//   callback's frames at the rate; at 48 kHz and 480 frames, 5 ms before is frame 240.
#import "Basic";
#import "String";
#import "Atomics";
#import "File";
#import "Extensions/Testing";
#import "audio-plugin";
#import "Math";
#import "Thread";
#import "audio-plugin/standalone";

// The live MIDI files aren't public in audio-plugin/standalone, so they're loaded here, with the imports the module gives
// them.
Rt :: #import "realtime";
Midi :: #import "midi";
#load "../midi_input.jai";
#load "../midi_alsa.jai";
#load "../midi_winmm.jai";

HERE :: #run tprint("%", #filepath);

// ---- ALSA ----------------------------------------------------------------------------------------------------

alsa_event_layout_is_alsa_libs :: (t: *Test) {
    // From alsa_layout.txt: "sizeof snd_seq_event_t 28", "offset type 0 flags 1 tag 2 queue 3 time 4 source 12 dest 14 data 16".
    expect_equal(size_of(Alsa_Seq_Event), 28);
    want := struct { name: string; offset: int; }.[
        .{"type", 0}, .{"flags", 1}, .{"tag", 2}, .{"queue", 3}, .{"time", 4},
        .{"source_client", 12}, .{"source_port", 13}, .{"dest_client", 14}, .{"dest_port", 15}, .{"data", 16},
    ];
    info := type_info(Alsa_Seq_Event);
    for w: want {
        found := false;
        for info.members if it.name == w.name { found = true; expect_equal(it.offset_in_bytes, w.offset, w.name); }
        expect(found, w.name);
    }
    // And the constants, against the lines that list them.
    text := fixture_text(t);
    expect(contains(text, "types NOTEON 6 NOTEOFF 7 KEYPRESS 8 CONTROLLER 10 PGMCHANGE 11 CHANPRESS 12 PITCHBEND 13 CONTROL14 14 NONREGPARAM 15 REGPARAM 16"));
    expect(ALSA_NOTEON == 6 && ALSA_NOTEOFF == 7 && ALSA_KEYPRESS == 8 && ALSA_CONTROLLER == 10 && ALSA_PGMCHANGE == 11 && ALSA_CHANPRESS == 12 && ALSA_PITCHBEND == 13 && ALSA_CONTROL14 == 14 && ALSA_NONREGPARAM == 15 && ALSA_REGPARAM == 16);
    expect(contains(text, "types SONGPOS 20 SONGSEL 21 QFRAME 22 START 30 CONTINUE 31 STOP 32 CLOCK 36 TUNE_REQUEST 40 RESET 41 SENSING 42 SYSEX 130"));
    expect(ALSA_SONGPOS == 20 && ALSA_SONGSEL == 21 && ALSA_QFRAME == 22 && ALSA_START == 30 && ALSA_CONTINUE == 31 && ALSA_STOP == 32 && ALSA_CLOCK == 36 && ALSA_TUNE_REQUEST == 40 && ALSA_RESET == 41 && ALSA_SENSING == 42 && ALSA_SYSEX == 130);
    expect(contains(text, "CLIENT_START 60") && contains(text, "PORT_CHANGE 65") && ALSA_CLIENT_START == 60 && ALSA_PORT_CHANGE == 65);
    expect(contains(text, "flags LENGTH_MASK 12 LENGTH_VARIABLE 4") && ALSA_LENGTH_MASK == 12 && ALSA_LENGTH_VARIABLE == 4);
} @test

// Each fixture's events decoded and joined, against the bytes written out by hand: every message with its status
// (the encoder saw running status), and the real-time bytes that came inside a note on where alsa-lib put them.
alsa_events_decode_to_midi_bytes :: (t: *Test) {
    fixtures := read_fixtures(t);
    Want :: struct { name: string; bytes: string; }
    wants := Want.[
        .{"channel", "903C64 903E65 803C00 B1075A C205 D32C E40040 A53D21 F8 F8 904063 FA FC FE FF"},
        .{"common", "F21020 F307 F135 F6"},
        .{"sysex_small", "F07E7F0601F7 914650"},
        .{"sysex_clock", "F8 F001020304F7"},
    ];
    for w: wants {
        f := find_fixture(fixtures, w.name);
        if !expect(f != null, w.name) continue;
        got: String_Builder;
        got.allocator = temp;
        for e: f.events {
            out: [12] u8;
            append(*got, hex(alsa_event_bytes(*e.event, *out, e.ext.data)));
        }
        expect_equal(builder_to_string(*got,, temp), replace(w.bytes, " ", "",, temp), w.name);
    }
    // Events the encoder doesn't make, by hand: a 14-bit controller (7 = 0x0123: MSB 2, LSB 0x23), an NRPN (param
    // 0x0105, value 0x0203) and an RPN, each as the controllers that carry them.
    ev: Alsa_Seq_Event;
    set :: (ev: *Alsa_Seq_Event, type: u8, channel: u8, param: u32, value: s32) {
        ev.* = .{};
        ev.type = type;
        ev.data[0] = channel;
        memcpy(ev.data.data + 4, *param, 4);
        memcpy(ev.data.data + 8, *value, 4);
    }
    out: [12] u8;
    set(*ev, ALSA_CONTROL14, 2, 7, 0x0123);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "B20702B22723");
    set(*ev, ALSA_CONTROL14, 2, 70, 0x45);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "B24645");
    set(*ev, ALSA_CONTROL14, 2, 31, 0x0123);        // the last with an LSB controller
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "B21F02B23F23");
    set(*ev, ALSA_CONTROL14, 2, 32, 0x0123);        // an LSB controller itself: one message, the low 7 bits
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "B22023");
    set(*ev, ALSA_NONREGPARAM, 0, 0x0105, 0x0203);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "B06302B06205B00604B02603");
    set(*ev, ALSA_REGPARAM, 15, 0, 0x2000);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "BF6500BF6400BF0640BF2600");
    set(*ev, ALSA_PITCHBEND, 0, 0, -8192);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "E00000");
    set(*ev, ALSA_PITCHBEND, 0, 0, 8191);
    expect_equal(hex(alsa_event_bytes(*ev, *out, null)), "E07F7F");
    set(*ev, ALSA_CLIENT_START, 0, 0, 0);
    expect_equal(alsa_event_bytes(*ev, *out, null).count, 0);
    // A SysEx without the variable-length flag isn't read.
    f := find_fixture(fixtures, "sysex_small");
    if expect(f != null) {
        e := f.events[0].event;
        e.flags = 0;
        expect_equal(alsa_event_bytes(*e, *out, f.events[0].ext.data).count, 0);
    }
} @test

// SysEx that alsa-lib split into chunks comes out of the input whole; one over the limit is dropped and counted, and
// what follows it still arrives.
alsa_sysex_chunks_join_in_the_input :: (t: *Test) {
    fixtures := read_fixtures(t);
    input: Midi_Input;
    expect(init_midi_input(*input, 16));
    defer Rt.close(*input.queue);
    feed :: (input: *Midi_Input, f: *Fixture, time: s64) {
        for e: f.events {
            out: [12] u8;
            midi_input_bytes(input, alsa_event_bytes(*e.event, *out, e.ext.data), time);
        }
    }
    split := find_fixture(fixtures, "sysex_split");
    if !expect(split != null && split.events.count == 3, "alsa-lib split the 42 bytes into 16, 16 and 10") return;
    feed(*input, split, 5);
    m := take(*input);
    expect(m.ok && m.sysex && m.bytes.count == 42);
    expect(m.bytes[0] == 0xF0 && m.bytes[41] == 0xF7);
    for 1..40 if m.bytes[it] != it { expect(false, tprint("byte % is %", it, m.bytes[it])); break; }
    expect_equal(m.time, 5);

    long := find_fixture(fixtures, "sysex_300");
    if !expect(long != null && long.events.count == 2) return;
    feed(*input, long, 6);
    midi_input_bytes(*input, .[0x90, 60, 1], 7);
    m = take(*input);
    expect(m.ok && !m.sysex && m.bytes.count == 3 && m.bytes[0] == 0x90 && m.time == 7, "the note after the long SysEx");
    expect_equal(input.dropped_sysex, 1);
    expect(!take(*input).ok);

    // Exactly at the limit passes: F0, 254 bytes, F7.
    at_limit: [MIDI_SYSEX_LIMIT] u8;
    at_limit[0] = 0xF0;
    for 1..at_limit.count - 2 at_limit[it] = cast(u8) (it & 0x7f);
    at_limit[at_limit.count - 1] = 0xF7;
    midi_input_bytes(*input, at_limit, 8);
    m = take(*input);
    expect(m.ok && m.sysex && m.bytes.count == MIDI_SYSEX_LIMIT, "a SysEx of exactly the limit");
    over: [MIDI_SYSEX_LIMIT + 1] u8;
    over[0] = 0xF0;
    over[over.count - 1] = 0xF7;
    midi_input_bytes(*input, over, 9);
    expect(!take(*input).ok, "one byte over");
    expect_equal(input.dropped_sysex, 2);
    // Over the limit and ended by the next SysEx's F0, not F7: still dropped and counted, and the next one passes.
    ended_by_f0: [302] u8;
    ended_by_f0[0] = 0xF0;
    for 1..299 ended_by_f0[it] = cast(u8) (it & 0x7f);
    ended_by_f0[300] = 0xF0;
    ended_by_f0[301] = 0x05;
    midi_input_bytes(*input, ended_by_f0, 10);
    midi_input_bytes(*input, .[0xF7], 11);
    m = take(*input);
    expect(m.ok && m.sysex && hex(m.bytes) == "F005F7", "the SysEx after it");
    expect(!take(*input).ok);
    expect_equal(input.dropped_sysex, 3);
} @test

alsa_library_loads_at_run_time :: (t: *Test) {
    #if OS != .LINUX { skip(t, "Linux only"); return; }
    else {
        // Every procedure resolves from the libasound.so.2 the loader finds. With no sequencer (no /dev/snd/seq, as in
        // containers and CI), opening says so and nothing else happens.
        error := load_alsa();
        if error == "no libasound.so.2 (alsa-lib isn't installed)" { skip(t, "no libasound.so.2 here"); return; }
        expect_equal(error, "");
        info := type_info(Alsa_Api);
        for info.members expect((cast(**void) ((cast(*u8) *alsa) + it.offset_in_bytes)).* != null, it.name);
        live: Live_Midi;
        backend, open_error := open_alsa_midi(*live, "live_midi test");
        if open_error {
            expect(begins_with(open_error, "the ALSA sequencer won't open: "), open_error);
            expect(!live.inputs[MAX_MIDI_INPUTS].ready, "nothing set up");
            print("    (no ALSA sequencer here: %)\n", open_error);
        } else {
            live.backend = backend;
            live.have_backend = true;
            ports: [..] Midi_Port;
            ports.allocator = temp;
            expect_equal(backend.list(backend.data, *ports), "");
            close_live_midi(*live);
        }
    }
} @test

// ---- WinMM ---------------------------------------------------------------------------------------------------

winmm_layout_and_short_messages :: (t: *Test) {
    // winmm_layout.c's asserts: mmsystem.h packs MIDIHDR to 1 byte.
    expect_equal(size_of(Midi_Hdr), 112);
    expect_equal(size_of(Midi_In_Caps), 76);
    want := struct { name: string; offset: int; }.[
        .{"data", 0}, .{"buffer_length", 8}, .{"bytes_recorded", 12}, .{"user", 16}, .{"flags", 24},
        .{"next", 28}, .{"reserved", 36}, .{"offset", 44}, .{"reserved_8", 48},
    ];
    for w: want for type_info(Midi_Hdr).members if it.name == w.name expect_equal(it.offset_in_bytes, w.offset, w.name);
    for type_info(Midi_In_Caps).members {
        if it.name == "name" expect_equal(it.offset_in_bytes, 8);
        if it.name == "support" expect_equal(it.offset_in_bytes, 72);
    }
    expect(MIM_DATA == 0x3C3 && MIM_LONGDATA == 0x3C4 && MIM_CLOSE == 0x3C2 && MIM_MOREDATA == 0x3CC && CALLBACK_FUNCTION == 0x30000);

    // dwParam1 of MIM_DATA: status, then data bytes, low byte first; only the status's own count is taken.
    Case :: struct { packed: u64; count: int; bytes: [3] u8; }
    cases := Case.[
        .{0x00643C90, 3, .[0x90, 0x3C, 0x64]},
        .{0x000005C2, 2, .[0xC2, 0x05, 0]},
        .{0x00AA05C2, 2, .[0xC2, 0x05, 0xAA]},     // a stray third byte isn't passed
        .{0x000000F8, 1, .[0xF8, 0, 0]},
        .{0x00201FF2, 3, .[0xF2, 0x1F, 0x20]},
        .{0x000007F3, 2, .[0xF3, 0x07, 0]},
        .{0x000000F6, 1, .[0xF6, 0, 0]},
        .{0x0000003C, 0, .[0x3C, 0, 0]},          // no status: nothing
    ];
    for c: cases {
        out: [3] u8;
        bytes := winmm_short_bytes(c.packed, *out);
        expect_equal(bytes.count, c.count, tprint("0x%", formatInt(c.packed, base = 16)));
        for i: 0..bytes.count - 1 expect_equal(bytes[i], c.bytes[i]);
    }
} @test

// What WinMM's callback does with each message, without WinMM: a SysEx buffer WinMM says is bad is counted and given
// back (else four of them would end SysEx input), and none is given back while closing.
winmm_messages :: (t: *Test) {
    input: Midi_Input;
    expect(init_midi_input(*input, 16));
    defer Rt.close(*input.queue);
    data := u8.[0xF0, 0x7E, 0x01, 0xF7];
    header: Midi_Hdr;
    header.data = data.data;
    header.bytes_recorded = data.count;
    expect(winmm_message(*input, MIM_LONGDATA, cast(u64) *header, 1, false) == *header);
    m := take(*input);
    expect(m.ok && hex(m.bytes) == "F07E01F7");
    expect(winmm_message(*input, MIM_LONGDATA, cast(u64) *header, 2, true) == null, "closing: kept");
    expect(take(*input).ok);
    // Half a SysEx, then a bad buffer: counted, given back, and the half dropped.
    header.bytes_recorded = 2;
    winmm_message(*input, MIM_LONGDATA, cast(u64) *header, 3, false);
    expect(winmm_message(*input, MIM_LONGERROR, cast(u64) *header, 4, false) == *header);
    expect_equal(input.dropped_sysex, 1);
    expect(winmm_message(*input, MIM_LONGERROR, cast(u64) *header, 5, true) == null);
    expect(winmm_message(*input, MIM_DATA, 0x00403C90, 6, false) == null);
    m = take(*input);
    expect(m.ok && hex(m.bytes) == "903C40" && m.time == 6, "the note after it, with no SysEx before");
    expect(!take(*input).ok);
    winmm_message(*input, MIM_CLOSE, 0, 7, true);
    expect_equal(input.lost, 0);
    winmm_message(*input, MIM_CLOSE, 0, 8, false);
    expect_equal(input.lost, 1);
    expect(MIM_LONGERROR == 0x3C6 && MIM_ERROR == 0x3C5 && MIDIERR_STILLPLAYING == 65);
} @test

// The system's own losses (ALSA's -ENOSPC) are said once each time they grow.
backend_losses_are_reported :: (t: *Test) {
    live: Live_Midi;
    live.backend.name = "ALSA sequencer";
    lines: [..] string;
    lines.allocator = temp;
    report_midi_losses(*live, collect, *lines);
    live.backend_lost = 2;
    report_midi_losses(*live, collect, *lines);
    report_midi_losses(*live, collect, *lines);
    expect_equal(joined(lines, "|"), "MIDI: ALSA sequencer lost events 2 times in all, as its own buffer overflowed");
} @test

// ---- The input's parser, queue and clock ---------------------------------------------------------------------

parsing_through_an_input :: (t: *Test) {
    input: Midi_Input;
    expect(init_midi_input(*input, 64));
    defer Rt.close(*input.queue);

    // Running status, a clock inside a note on, active sensing dropped, and a SysEx split over three calls with a
    // clock inside it, all fed one byte a call.
    stream := u8.[0x90, 60, 100, 62, 0xF8, 101, 0xFE, 0x80, 60, 0, 0xF0, 0x7E, 0xF8, 0x01, 0x02, 0xF7, 0xB3, 7, 127, 0xE0, 0, 0x40];
    for stream midi_input_bytes(*input, .[it], it_index);
    Want :: struct { bytes: string; time: s64; }
    wants := Want.[
        .{"903C64", 2},         // complete at its third byte
        .{"F8", 4},             // the clock, before the note on it interrupted
        .{"903E65", 5},
        .{"803C00", 9},
        .{"F8", 12},
        .{"F07E0102F7", 15},
        .{"B3077F", 18},
        .{"E00040", 21},
    ];
    for w: wants {
        m := take(*input);
        if !expect(m.ok, tprint("message % missing", it_index)) break;
        expect_equal(hex(m.bytes), w.bytes);
        expect_equal(m.time, w.time, w.bytes);
    }
    expect(!take(*input).ok);
    expect_equal(input.received, 8);
    expect_equal(input.dropped_full, 0);

    // The same bytes in one call give the same messages.
    midi_input_bytes(*input, stream, 100);
    for w: wants { m := take(*input); expect(m.ok && hex(m.bytes) == w.bytes && m.time == 100); }
    expect(!take(*input).ok);
} @test

// An input opened again starts with a fresh parser: no running status or half a SysEx from before.
reopening_resets_the_parser :: (t: *Test) {
    input: Midi_Input;
    expect(init_midi_input(*input, 16));
    defer Rt.close(*input.queue);
    midi_input_bytes(*input, .[0x90, 60, 100], 1);
    expect(take(*input).ok);
    midi_input_bytes(*input, .[62, 101], 2);           // running status
    expect(take(*input).ok);
    atomic_add(*input.generation, 1);                  // what take_midi_input does
    midi_input_bytes(*input, .[64, 102], 3);
    expect(!take(*input).ok, "running status from before the reopening");
    midi_input_bytes(*input, .[0xF0, 1, 2], 4);
    atomic_add(*input.generation, 1);
    midi_input_bytes(*input, .[3, 0xF7, 0x91, 1, 2], 5);
    m := take(*input);
    expect(m.ok && hex(m.bytes) == "910102", "half a SysEx from before");
    expect(!take(*input).ok);
} @test

live_frames_from_times :: (t: *Test) {
    now: s64 = 1_000_000_000;
    // 480 frames at 48 kHz: the 10 ms before `now`.
    expect_equal(live_midi_frame(now - 5_000_000, now, 480, 48000), 240);
    expect_equal(live_midi_frame(now - 10_000_000, now, 480, 48000), 0);
    expect_equal(live_midi_frame(now - 10_000_000 + 1, now, 480, 48000), 0);
    expect_equal(live_midi_frame(now - 10_000_000 + 20_834, now, 480, 48000), 1);      // 20834 ns is 1.000032 frames
    expect_equal(live_midi_frame(now - 10_000_000 + 20_833, now, 480, 48000), 0);      // 0.999984
    expect_equal(live_midi_frame(now - 1, now, 480, 48000), 479);
    expect_equal(live_midi_frame(now - 60_000_000, now, 480, 48000), 0);             // late: the first frame
    expect_equal(live_midi_frame(now, now, 480, 48000), -1);                         // waits for the next callback
    expect_equal(live_midi_frame(now + 5, now, 480, 48000), -1);
    // 256 frames at 44.1 kHz span 5804988.66 ns, taken as 5804989; half of it before `now` is 2902495 ns into the span,
    // frame 128.0000295.
    expect_equal(live_midi_frame(now - 2_902_494, now, 256, 44100), 128);
    expect_equal(live_midi_frame(now - 2_902_495, now, 256, 44100), 127);
    // In order: a later time never lands earlier.
    last := 0;
    for 0..9999 {
        f := live_midi_frame(now - 10_000_000 + it * 1000, now, 480, 48000);
        expect(f >= last);
        last = f;
    }
    expect_equal(last, 479);
} @test

// A full queue drops what comes and counts it; the oldest stay, and once the audio thread has read, new ones fit.
a_full_queue_drops_and_counts :: (t: *Test) {
    input: Midi_Input;
    expect(init_midi_input(*input, 4));
    defer Rt.close(*input.queue);
    input.name = "Keys";
    for 0..9 midi_input_bytes(*input, .[0x90, cast(u8) (60 + it), 100], it);
    expect_equal(input.dropped_full, 6);
    expect_equal(input.received, 4);
    for 0..3 {
        m := take(*input);
        expect(m.ok && m.bytes[1] == 60 + it, tprint("the %th kept", it));
    }
    expect(!take(*input).ok);
    midi_input_bytes(*input, .[0x80, 60, 0], 20);
    expect(take(*input).ok);
    // A SysEx that doesn't fit is dropped the same way.
    for 0..3 midi_input_bytes(*input, .[0x90, 1, 1], 21);
    midi_input_bytes(*input, .[0xF0, 1, 0xF7], 22);
    expect_equal(input.dropped_full, 7);

    // The main thread reports it once, then only when it grows.
    live: Live_Midi;
    live.inputs[0] = input;
    lines: [..] string;
    lines.allocator = temp;
    report_midi_losses(*live, collect, *lines);
    report_midi_losses(*live, collect, *lines);
    expect_equal(lines.count, 1);
    if lines.count expect_equal(lines[0], "MIDI \"Keys\": 7 messages dropped in all, as the audio thread fell behind");
    live.inputs[0] = .{};
} @test

// ---- Choosing inputs, and hot-plug ---------------------------------------------------------------------------

choosing_inputs :: (t: *Test) {
    ports := Midi_Port.[.{name = "Keystation 49"}, .{name = "Midi Through Port-0"}, .{name = "Launchpad X"}, .{name = "USB MIDI"}, .{name = "USB MIDI"}];
    make_midi_names_unique(ports);
    expect(ports[3].name == "USB MIDI" && ports[4].name == "USB MIDI (2)");
    names :: (wanted: [] Midi_Wanted, ports: [] Midi_Port) -> string {
        b: String_Builder;
        b.allocator = temp;
        for ports if midi_port_wanted(wanted, it) print_to_builder(*b, "%;", it.name);
        return builder_to_string(*b,, temp);
    }
    w, error := resolve_midi_wanted(.["key"], ports);
    expect_equal(error, "");
    expect_equal(names(w, ports), "Keystation 49;");
    free_midi_wanted(w);
    w, error = resolve_midi_wanted(.["2", "usb midi (2)"], ports);
    expect_equal(names(w, ports), "Launchpad X;USB MIDI (2);");
    expect(w[0].exact == "Launchpad X" && w[0].id == ports[2].id, "a number names an input by its system name and id");
    free_midi_wanted(w);
    w, error = resolve_midi_wanted(.["ALL"], ports);
    expect_equal(names(w, ports), "Keystation 49;Midi Through Port-0;Launchpad X;USB MIDI;USB MIDI (2);");
    expect(midi_port_wanted(w, .{name = "anything later"}));
    free_midi_wanted(w);
    w, error = resolve_midi_wanted(.["nothing like it"], ports);
    expect_equal(error, "");                            // it may come later
    expect_equal(names(w, ports), "");
    free_midi_wanted(w);
    w, error = resolve_midi_wanted(.["5"], ports);
    expect_equal(error, "no MIDI input 5: --list numbers them 0 to 4");
    w, error = resolve_midi_wanted(.["0"], .[]);
    expect_equal(error, "no MIDI input 0 (there are none)");
    w, error = resolve_midi_wanted(.["-1"], ports);
    expect(error != "");
} @test

// A model of a platform: the test changes its list, and it records what's opened and closed.
Model :: struct {
    ports: [..] Midi_Port;
    changed: bool;
    opened: [..] string;
    closed: [..] string;
    fail_open: string;
    stable := true;
}

model_backend :: (m: *Model) -> Midi_Backend {
    b: Midi_Backend;
    b.data = m;
    b.name = "model";
    b.stable_ids = m.stable;
    b.list = (data: *void, ports: *[..] Midi_Port) -> string { for (cast(*Model) data).ports array_add(ports, it); return ""; };
    b.open = (data: *void, port: Midi_Port, input: *Midi_Input) -> string {
        m := cast(*Model) data;
        if port.name == m.fail_open return "it's busy";
        array_add(*m.opened, tprint("%#%", port.name, port.id));
        return "";
    };
    b.close = (data: *void, input: *Midi_Input) { array_add(*(cast(*Model) data).closed, tprint("%#%", input.name, input.id)); };
    b.changed = (data: *void) -> bool { m := cast(*Model) data; c := m.changed; m.changed = false; return c; };
    b.shut = (data: *void) {};
    return b;
}

collect :: (line: string, data: *void) { array_add(cast(*[..] string) data, copy_string(line,, temp)); }

inputs_come_and_go :: (t: *Test) {
    m: Model;
    m.ports.allocator = temp;
    m.opened.allocator = temp;
    m.closed.allocator = temp;
    array_add(*m.ports, .{name = "Keystation 49", id = 0x1400}, .{name = "Midi Through Port-0", id = 0x0e00}, .{name = "Launchpad X", id = 0x1800});
    live: Live_Midi;
    live.queue_messages = 8;
    live.backend = model_backend(*m);
    live.have_backend = true;
    defer close_live_midi(*live);
    lines: [..] string;
    lines.allocator = temp;

    error: string;
    live.wanted, error = resolve_midi_wanted(.["key", "1"], m.ports);
    update_midi_inputs(*live, 0, collect, *lines, force = true);
    expect_equal(joined(m.opened), "Keystation 49#5120 Midi Through Port-0#3584");
    expect(live.inputs[0].in_use && live.inputs[0].name == "Keystation 49" && live.inputs[1].name == "Midi Through Port-0");
    expect_equal(joined(lines, "|"), "MIDI input from \"Keystation 49\"|MIDI input from \"Midi Through Port-0\"");

    // Nothing changes, and under a second has passed: the list isn't even asked for again.
    array_reset_keeping_memory(*lines);
    m.ports[2].name = "Keystation 88";
    update_midi_inputs(*live, 0.5, collect, *lines);
    expect_equal(m.opened.count, 2);
    // A second later it is, and the new one matching "key" opens.
    update_midi_inputs(*live, 1.0, collect, *lines);
    expect_equal(joined(m.opened), "Keystation 49#5120 Midi Through Port-0#3584 Keystation 88#6144");

    // The keyboard is unplugged: closed, its input kept for it.
    array_reset_keeping_memory(*lines);
    array_ordered_remove_by_index(*m.ports, 0);
    m.changed = true;
    update_midi_inputs(*live, 1.1, collect, *lines);
    expect_equal(joined(m.closed), "Keystation 49#5120");
    expect(!live.inputs[0].in_use);
    expect_equal(joined(lines, "|"), "MIDI input \"Keystation 49\" is gone; it's opened again if it comes back");
    // Bytes already queued from it still reach the audio thread.
    // It comes back at another address, and the Through port moves in the list: both are found by name, the
    // keyboard in its old input, with its parser reset.
    generation := live.inputs[0].generation;
    array_insert_at(*m.ports, .{name = "Keystation 49", id = 0x2000}, 0);
    m.changed = true;
    update_midi_inputs(*live, 1.2, collect, *lines);
    expect_equal(m.opened[m.opened.count - 1], "Keystation 49#8192");
    expect(live.inputs[0].in_use && live.inputs[0].id == 0x2000 && live.inputs[0].generation == generation + 1);
    expect_equal(live.inputs[3].ready, 0);

    // One that won't open is said once, and tried again at each list; said again only after it has gone and come
    // back, and not after it opens.
    array_reset_keeping_memory(*lines);
    m.fail_open = "Keystation 61";
    array_add(*m.ports, .{name = "Keystation 61", id = 0x2100});
    m.changed = true;
    for 0..5 update_midi_inputs(*live, 1.3 + it, collect, *lines);
    expect_equal(joined(lines, "|"), "MIDI input \"Keystation 61\" won't open: it's busy");
    last := m.ports[m.ports.count - 1];
    m.ports.count -= 1;
    update_midi_inputs(*live, 8, collect, *lines);
    array_add(*m.ports, last);
    update_midi_inputs(*live, 9, collect, *lines);
    expect_equal(lines.count, 2, "said again after it came back");
    m.fail_open = "";
    update_midi_inputs(*live, 10, collect, *lines);
    expect_equal(lines[lines.count - 1], "MIDI input from \"Keystation 61\"");
} @test

// Two devices of one name (the verifier's case): each input is the device it was opened on, whichever goes.
two_inputs_of_one_name :: (t: *Test) {
    for stable: bool.[true, false] {
        m: Model;
        m.stable = stable;
        m.ports.allocator = temp;
        m.opened.allocator = temp;
        m.closed.allocator = temp;
        array_add(*m.ports, .{name = "USB MIDI", id = 0x1400}, .{name = "USB MIDI", id = 0x1800});
        if !stable { m.ports[0].id = 0; m.ports[1].id = 1; }
        live: Live_Midi;
        live.queue_messages = 2;
        live.backend = model_backend(*m);
        live.have_backend = true;
        lines: [..] string;
        lines.allocator = temp;
        error: string;
        live.wanted, error = resolve_midi_wanted(.["all"], m.ports);
        update_midi_inputs(*live, 0, collect, *lines, force = true);
        expect_equal(joined(m.opened), ifx stable then "USB MIDI#5120 USB MIDI (2)#6144" else "USB MIDI#0 USB MIDI (2)#1");
        // The first is unplugged. On ALSA the address tells which; WinMM says which with MIM_CLOSE, and the other
        // moves up to number 0.
        array_ordered_remove_by_index(*m.ports, 0);
        if !stable { m.ports[0].id = 0; live.inputs[0].lost = 1; }
        m.changed = true;
        update_midi_inputs(*live, 0.1, collect, *lines);
        expect_equal(joined(m.closed), ifx stable then "USB MIDI#5120" else "USB MIDI#0", tprint("stable %", stable));
        expect(!live.inputs[0].in_use && live.inputs[1].in_use, "the one left stays open");
        expect(live.inputs[1].name == "USB MIDI" && live.inputs[1].id == m.ports[0].id, "and is known by its new name and number");
        expect_equal(m.opened.count, 2);
        close_live_midi(*live);
    }

    // --midi-in 1: the second of the pair. The other goes: it stays open. It goes and comes back: it's taken again.
    m: Model;
    m.ports.allocator = temp;
    m.opened.allocator = temp;
    m.closed.allocator = temp;
    array_add(*m.ports, .{name = "USB MIDI", id = 0x1400}, .{name = "USB MIDI", id = 0x1800});
    live: Live_Midi;
    live.queue_messages = 2;
    live.backend = model_backend(*m);
    live.have_backend = true;
    defer close_live_midi(*live);
    lines: [..] string;
    lines.allocator = temp;
    error: string;
    live.wanted, error = resolve_midi_wanted(.["1"], m.ports);
    update_midi_inputs(*live, 0, collect, *lines, force = true);
    expect_equal(joined(m.opened), "USB MIDI (2)#6144");
    update_midi_inputs(*live, 0.05, collect, *lines, force = true);
    expect_equal(joined(m.opened), "USB MIDI (2)#6144", "a number takes one input, not each of its name");
    array_ordered_remove_by_index(*m.ports, 0);
    m.changed = true;
    update_midi_inputs(*live, 0.1, collect, *lines);
    expect_equal(m.closed.count, 0, "the other one going leaves it open");
    expect(live.inputs[0].in_use && live.inputs[0].name == "USB MIDI");
    m.ports.count = 0;
    m.changed = true;
    update_midi_inputs(*live, 0.2, collect, *lines);
    expect_equal(joined(m.closed), "USB MIDI#6144");
    array_add(*m.ports, .{name = "USB MIDI", id = 0x2000}, .{name = "USB MIDI", id = 0x2100});
    m.changed = true;
    update_midi_inputs(*live, 0.3, collect, *lines);
    expect_equal(joined(m.opened), "USB MIDI (2)#6144 USB MIDI#8192", "back: one of the name, not both");
} @test

// A device unplugged and back at another address before the next list: the backend marked the input lost (ALSA's
// PORT_EXIT, WinMM's MIM_CLOSE), so it's closed and opened at the new one at once. Without the mark, on ALSA the
// next list finds the old address gone, as inputs_come_and_go shows.
back_at_another_address_before_a_list :: (t: *Test) {
    for stable: bool.[true, false] {
        m: Model;
        m.stable = stable;
        m.ports.allocator = temp;
        m.opened.allocator = temp;
        m.closed.allocator = temp;
        array_add(*m.ports, .{name = "Keystation 49", id = 0x1400});
        live: Live_Midi;
        live.queue_messages = 2;
        live.backend = model_backend(*m);
        live.have_backend = true;
        lines: [..] string;
        lines.allocator = temp;
        error: string;
        live.wanted, error = resolve_midi_wanted(.["key"], m.ports);
        update_midi_inputs(*live, 0, collect, *lines, force = true);
        // Gone (ALSA's PORT_EXIT or WinMM's MIM_CLOSE marks it lost) and back at another address.
        m.ports[0].id = 0x2000;
        atomic_write(*live.inputs[0].lost, 1);
        update_midi_inputs(*live, 0.1, collect, *lines);     // no `changed` from the backend, and within the second
        expect_equal(joined(m.closed), "Keystation 49#5120", tprint("stable %", stable));
        expect_equal(joined(m.opened), "Keystation 49#5120 Keystation 49#8192");
        expect(live.inputs[0].in_use && live.inputs[0].id == 0x2000 && !live.inputs[0].lost);
        // The same address back after a PORT_EXIT (ALSA reuses them): the connection went with the port, so it's
        // made again.
        if stable {
            atomic_write(*live.inputs[0].lost, 1);
            update_midi_inputs(*live, 0.2, collect, *lines);
            expect_equal(joined(m.opened), "Keystation 49#5120 Keystation 49#8192 Keystation 49#8192");
        }
        close_live_midi(*live);
    }
    // No mark, on ALSA: the next list sees the address changed, and moves the input to it.
    m: Model;
    m.ports.allocator = temp;
    m.opened.allocator = temp;
    m.closed.allocator = temp;
    array_add(*m.ports, .{name = "Keystation 49", id = 0x1400});
    live: Live_Midi;
    live.queue_messages = 2;
    live.backend = model_backend(*m);
    live.have_backend = true;
    defer close_live_midi(*live);
    lines: [..] string;
    lines.allocator = temp;
    error: string;
    live.wanted, error = resolve_midi_wanted(.["0"], m.ports);
    update_midi_inputs(*live, 0, collect, *lines, force = true);
    m.ports[0].id = 0x2000;
    update_midi_inputs(*live, 1.5, collect, *lines);
    expect_equal(joined(m.closed), "Keystation 49#5120");
    expect_equal(joined(m.opened), "Keystation 49#5120 Keystation 49#8192");
} @test

// ALSA's announcements mark the inputs of a port or client that left.
alsa_announcements_mark_lost_inputs :: (t: *Test) {
    inputs: [3] Midi_Input;
    sources := s64.[0x1400, 0x1401, 0x1800];
    ev: Alsa_Seq_Event;
    ev.type = ALSA_PORT_EXIT;
    ev.data[0] = 0x14;
    ev.data[1] = 1;
    expect(alsa_announcement(*ev, sources, inputs));
    expect(inputs[0].lost == 0 && inputs[1].lost == 1 && inputs[2].lost == 0);
    ev.type = ALSA_CLIENT_EXIT;
    ev.data[1] = 0;
    expect(alsa_announcement(*ev, sources, inputs));
    expect(inputs[0].lost == 1 && inputs[2].lost == 0);
    ev.type = ALSA_PORT_EXIT;
    ev.data[0] = 0x18;
    ev.data[1] = 1;                 // another port of that client
    expect(alsa_announcement(*ev, sources, inputs));
    expect_equal(inputs[2].lost, 0);
    ev.type = ALSA_NOTEON;
    expect(!alsa_announcement(*ev, sources, inputs));
    ev.type = 63;                   // PORT_START: a re-list, nothing lost
    inputs[2].lost = 0;
    expect(alsa_announcement(*ev, sources, inputs));
    expect_equal(inputs[2].lost, 0);
    expect(contains(fixture_text(t), "PORT_START 63 PORT_EXIT 64") && contains(fixture_text(t), "CLIENT_EXIT 61"));
} @test

too_many_inputs :: (t: *Test) {
    m: Model;
    m.ports.allocator = temp;
    m.opened.allocator = temp;
    m.closed.allocator = temp;
    for 0..MAX_MIDI_INPUTS array_add(*m.ports, .{name = tprint("Pad %", it), id = cast(u64) it});
    live: Live_Midi;
    live.queue_messages = 2;
    live.backend = model_backend(*m);
    live.have_backend = true;
    defer close_live_midi(*live);
    lines: [..] string;
    lines.allocator = temp;
    error: string;
    live.wanted, error = resolve_midi_wanted(.["all"], m.ports);
    update_midi_inputs(*live, 0, collect, *lines, force = true);
    update_midi_inputs(*live, 5, collect, *lines);
    expect_equal(m.opened.count, MAX_MIDI_INPUTS);
    said := 0;
    for lines if begins_with(it, "MIDI: only 16 inputs") said += 1;
    expect_equal(said, 1, "said once");
} @test

// ---- To the plugin -------------------------------------------------------------------------------------------

Recorder :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.live-midi", name = "Recorder", vendor = "jai-libs", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1};
    seen: [32] struct { kind: Plugin_Event_Kind; at: int; key: int; midi: [3] u8; };
    count: int;

    process :: (r: *Recorder, block: *Process_Block) {
        for i: 0..block.frames - 1 block.outputs[0][i] = 0;
    }
    // The hook sees each event at the block's `offset`: where the runner had got to.
    event :: (r: *Recorder, e: *Plugin_Event, block: *Process_Block) {
        if r.count < r.seen.count { r.seen[r.count] = .{e.kind, block.offset, e.note.key, e.midi}; r.count += 1; }
    }
}

// Live events and a file's merged in time order, each at the sample its time maps to, over a callback split in two
// blocks, with nothing allocated on the audio thread.
events_reach_the_plugin_at_their_samples :: (t: *Test) {
    class := make_plugin_class(Recorder);
    instance := create_instance(*class);
    defer destroy_instance(instance);
    activate(instance, 48000, 256);
    recorder := cast(*Recorder) instance.user;
    old := audio_allocation_policy;
    audio_allocation_policy = .COUNT;
    defer audio_allocation_policy = old;

    live: Live_Midi;
    defer close_live_midi(*live);
    a := *live.inputs[0];
    b := *live.inputs[3];
    expect(init_midi_input(a, 16) && init_midi_input(b, 16));
    now: s64 = 5_000_000_000;
    span: s64 = 10_000_000;                 // 480 frames at 48 kHz
    // A time within frame f: f / 48000 s into the span, plus half a frame's 20833 ns.
    at :: (now: s64, span: s64, frame: int) -> s64 { return now - span + cast(s64) frame * 1_000_000_000 / 48000 + 10_000; }
    midi_input_bytes(a, .[0x90, 65, 1], now - 2 * span);    // late: frame 0
    midi_input_bytes(a, .[0x90, 60, 127], at(now, span, 10));
    midi_input_bytes(b, .[0x90, 62, 64], at(now, span, 100));
    midi_input_bytes(a, .[0xB0, 1, 5], at(now, span, 300));
    midi_input_bytes(b, .[0xF0, 1, 0xF7], at(now, span, 310));     // counted, not delivered
    midi_input_bytes(a, .[0x80, 60, 0], at(now, span, 479));
    midi_input_bytes(b, .[0x90, 64, 0], now);            // not yet: the next callback's

    file: [3] Timed_Event;
    file[0] = .{frame = 1000 + 50, event = .{kind = .NOTE_ON, note = .{key = 70}}};
    file[1] = .{frame = 1000 + 100, event = .{kind = .NOTE_ON, note = .{key = 71}}};
    file[2] = .{frame = 1000 + 480, event = .{kind = .NOTE_ON, note = .{key = 72}}};  // the next callback's
    next_file := 0;

    output: [256] float;
    outs := *float.[output.data];
    with_audio_context(instance, #code {
        cursor := begin_live_midi(*live, now, 480, 48000);
        done := 0;
        while done < 480 {
            n := min(480 - done, 256);
            runner := begin_block(instance, n, .[], outs);
            deliver_due_events(*runner, done, n, file, *next_file, 1000, *cursor);
            finish_block(*runner);
            done += n;
        }
    });
    expect_equal(instance.audio_allocations, 0);
    // Blocks of 256 and 224: an event at callback frame f is at f in the first, f - 256 in the second.
    Want :: struct { kind: Plugin_Event_Kind; at: int; key: int; }
    wants := Want.[
        .{.NOTE_ON, 0, 65},         // the late one
        .{.NOTE_ON, 10, 60},
        .{.NOTE_ON, 50, 70},        // from the file
        .{.NOTE_ON, 100, 71},       // live and file at the same frame: the file's first
        .{.NOTE_ON, 100, 62},
        .{.MIDI, 300 - 256, 0},
        .{.NOTE_OFF, 479 - 256, 60},
    ];
    expect_equal(recorder.count, wants.count);
    for w: wants {
        if it_index >= recorder.count break;
        s := recorder.seen[it_index];
        expect(s.kind == w.kind && s.at == w.at && (w.kind == .MIDI || s.key == w.key), tprint("event %: % at % key %", it_index, s.kind, s.at, s.key));
    }
    if recorder.count > 5 expect(recorder.seen[5].midi[0] == 0xB0 && recorder.seen[5].midi[1] == 1 && recorder.seen[5].midi[2] == 5);
    expect_equal(b.sysex_unused, 1);
    expect_equal(next_file, 2);
    // What waits for the next callback is still queued.
    m := take(b);
    expect(m.ok && m.bytes[1] == 64);
} @test

// A message that reaches its queue during the callback, stamped earlier than one already delivered from another
// input, is delivered where the callback has got to, never before it.
live_events_never_go_back :: (t: *Test) {
    live: Live_Midi;
    defer close_live_midi(*live);
    a := *live.inputs[0];
    b := *live.inputs[1];
    expect(init_midi_input(a, 4) && init_midi_input(b, 4));
    now: s64 = 1_000_000_000;
    span: s64 = 10_000_000;
    midi_input_bytes(a, .[0x90, 60, 1], now - span + 300 * 1_000_000_000 / 48000);
    cursor := begin_live_midi(*live, now, 480, 48000);
    frame, input, message, ok := next_live_midi(*cursor, 480);
    expect(ok && frame == 300 && input == 0);
    take_live_midi(*cursor, input, frame);
    midi_input_bytes(b, .[0x90, 61, 1], now - span + 100 * 1_000_000_000 / 48000);
    frame, input, message, ok = next_live_midi(*cursor, 480);
    expect(ok && input == 1 && frame == 300, tprint("at %", frame));
} @test

// ---- Helpers -------------------------------------------------------------------------------------------------

Taken :: struct { ok: bool; sysex: bool; time: s64; bytes: [] u8; }

// Takes the oldest message of an input's queue, as the audio thread would, into temporary storage.
take :: (input: *Midi_Input) -> Taken {
    slot, ok := Rt.begin_receive(*input.queue);
    if !ok return .{};
    m := cast(*Live_Midi_Message) slot.data;
    result: Taken;
    result.ok = true;
    result.sysex = m.sysex;
    result.time = m.time;
    result.bytes = NewArray(m.count, u8,, temp);
    if m.sysex memcpy(result.bytes.data, slot.data + size_of(Live_Midi_Message), m.count);
    else memcpy(result.bytes.data, m.data.data, m.count);
    Rt.end_receive(*input.queue);
    return result;
}

hex :: (bytes: [] u8) -> string {
    b: String_Builder;
    b.allocator = temp;
    for bytes print_to_builder(*b, "%", formatInt(it, base = 16, minimum_digits = 2));
    return to_upper_copy(builder_to_string(*b,, temp),, temp);
}

joined :: (items: [] string, separator := " ") -> string {
    return join(..items, separator,, temp);
}

Fixture :: struct {
    name: string;
    events: [..] struct { event: Alsa_Seq_Event; ext: [] u8; };
}

fixture_text :: (t: *Test) -> string {
    text, ok := read_entire_file(tprint("%midi/alsa_layout.txt", path_of(HERE)),, temp);
    expect(ok, "tests/midi/alsa_layout.txt");
    return text;
}

path_of :: (file: string) -> string {
    i := find_index_from_right(file, #char "/");
    return ifx i >= 0 then slice(file, 0, i + 1) else "";
}

// The FIXTURE and EVENT lines of alsa_layout.txt: each event's 28 bytes, and the data of a SysEx's pointer.
read_fixtures :: (t: *Test) -> [] Fixture {
    fixtures: [..] Fixture;
    fixtures.allocator = temp;
    text := fixture_text(t);
    unhex :: (s: string) -> [] u8 {
        out := NewArray(s.count / 2, u8,, temp);
        digit :: (c: u8) -> u8 { return ifx c <= #char "9" then c - #char "0" else c - #char "A" + 10; }
        for 0..out.count - 1 out[it] = (digit(s[2 * it]) << 4) | digit(s[2 * it + 1]);
        return out;
    }
    for line: split(text, "\n",, temp) {
        words := split(line, " ",, temp);
        if words.count >= 2 && words[0] == "FIXTURE" {
            f := array_add(*fixtures);
            f.name = words[1];
            f.events.allocator = temp;
        } else if words.count >= 2 && words[0] == "EVENT" && fixtures.count {
            e := array_add(*fixtures[fixtures.count - 1].events);
            bytes := unhex(words[1]);
            assert(bytes.count == 28);
            memcpy(*e.event, bytes.data, 28);
            if words.count >= 4 && words[2] == "EXT" e.ext = unhex(words[3]);
        }
    }
    return fixtures;
}

find_fixture :: (fixtures: [] Fixture, name: string) -> *Fixture {
    for * fixtures if it.name == name return it;
    return null;
}
