#import "Basic";
#import "Extensions/Testing";
#import "midi";

version_is_the_constant :: (t: *Test) {
    expect_equal(midi_version(), MIDI_VERSION);
} @test

parse_all :: (p: *Midi_Parser, bytes: [] u8) -> [..] Midi_Message {
    out: [..] Midi_Message;
    out.allocator = temp;
    for midi_messages(p, bytes) array_add(*out, it);
    return out;
}

// Every channel voice message, hand-assembled from the MIDI 1.0 status table (M2-104-UM Table 28 repeats it).
parses_channel_voice_messages :: (t: *Test) {
    p: Midi_Parser;
    got := parse_all(*p, u8.[0x83, 60, 64, 0x94, 61, 100, 0xA5, 62, 7, 0xB6, 7, 99, 0xC7, 5, 0xD8, 77, 0xE9, 0x00, 0x40, 0xEA, 0x7F, 0x7F, 0xEB, 0x00, 0x00]);
    require_equal(got.count, 9);
    expect_equal(got[0], midi_note_off(3, 60, 64));
    expect_equal(got[1], midi_note_on(4, 61, 100));
    expect_equal(got[2], midi_poly_pressure(5, 62, 7));
    expect_equal(got[3], midi_control_change(6, .VOLUME, 99));
    expect_equal(got[4], midi_program_change(7, 5));
    expect_equal(got[5], midi_channel_pressure(8, 77));
    expect_equal(got[6].bend, 0); // 0x40 0x00 is the centre, 8192
    expect_equal(got[7].bend, 8191);
    expect_equal(got[8].bend, -8192);
    expect_equal(got[8].channel, 11);
} @test

// MIDI 1.0's own example of running status is the SMF 1.0 appendix: 92 30 60, then 3C 60 with no status.
running_status_carries_and_real_time_does_not_break_it :: (t: *Test) {
    p: Midi_Parser;
    got := parse_all(*p, u8.[0x92, 0x30, 0x60, 0x3C, 0xF8, 0x60, 0x43, 0x40]);
    require_equal(got.count, 4);
    expect_equal(got[0], midi_note_on(2, 0x30, 0x60));
    expect_equal(got[1].kind, Midi_Kind.CLOCK); // between the bytes of the second note
    expect_equal(got[2], midi_note_on(2, 0x3C, 0x60));
    expect_equal(got[3], midi_note_on(2, 0x43, 0x40));
    expect(is_note_on(got[3]));
    off := midi_note_on(2, 60, 0);
    expect(is_note_off(off) && !is_note_on(off));
} @test

system_common_clears_running_status :: (t: *Test) {
    p: Midi_Parser;
    got := parse_all(*p, u8.[0x90, 60, 1, 0xF3, 5, 61, 2, 0xF2, 0x7F, 0x01, 0xF1, 0x35, 0xF6]);
    require_equal(got.count, 5);
    expect_equal(got[0], midi_note_on(0, 60, 1));
    expect_equal(got[1], midi_song_select(5));
    expect_equal(got[2], midi_song_position(255)); // 0x01 << 7 | 0x7F; the stray 61 2 before it were dropped
    expect_equal(got[3], midi_mtc_quarter_frame(3, 5));
    expect_equal(got[4].kind, Midi_Kind.TUNE_REQUEST);
} @test

channel_mode_messages_get_their_kinds :: (t: *Test) {
    p: Midi_Parser;
    got := parse_all(*p, u8.[0xB0, 120, 0, 121, 0, 122, 127, 123, 0, 124, 0, 125, 0, 126, 4, 127, 0]);
    require_equal(got.count, 8);
    KINDS :: Midi_Kind.[.ALL_SOUND_OFF, .RESET_ALL_CONTROLLERS, .LOCAL_CONTROL, .ALL_NOTES_OFF, .OMNI_OFF, .OMNI_ON, .MONO_ON, .POLY_ON];
    for KINDS expect_equal(got[it_index].kind, it);
    expect_equal(got[6].value, 4);
    // And they encode back to the same bytes.
    bytes, count := encode(got[2]);
    expect_equal(count, 3);
    expect_equal(bytes, u8.[0xB0, 122, 127]);
} @test

sysex_into_the_callers_buffer :: (t: *Test) {
    buffer: [16] u8;
    p := Midi_Parser.{ sysex_buffer = buffer };
    // GM System On, with a clock in the middle, then a note.
    got := parse_all(*p, u8.[0xF0, 0x7E, 0x7F, 0xF8, 0x09, 0x01, 0xF7, 0x90, 64, 1]);
    require_equal(got.count, 3);
    expect_equal(got[0].kind, Midi_Kind.CLOCK);
    expect_equal(got[1].kind, Midi_Kind.SYSEX);
    expect_equal(got[2], midi_note_on(0, 64, 1));

    // `parse` stops after a SysEx so its data stays valid.
    out: [8] Midi_Message;
    bytes := u8.[0xF0, 1, 2, 3, 0xF7, 0xF0, 4, 0xF7];
    count, used := parse(*p, bytes, out);
    expect_equal(count, 1);
    expect_equal(used, 5);
    expect_equal(out[0].sysex, u8.[1, 2, 3]);
    count, used = parse(*p, array_view(bytes, used), out);
    expect_equal(count, 1);
    expect_equal(out[0].sysex, u8.[4]);
} @test

sysex_ended_by_another_status_and_overflow :: (t: *Test) {
    buffer: [2] u8;
    p := Midi_Parser.{ sysex_buffer = buffer };
    got := parse_all(*p, u8.[0xF0, 1, 2, 3, 0xF6]);
    require_equal(got.count, 2);
    expect_equal(got[0].kind, Midi_Kind.SYSEX);
    expect_equal(got[0].sysex, u8.[1, 2]);
    expect(p.sysex_overflowed);
    expect_equal(got[1].kind, Midi_Kind.TUNE_REQUEST); // the byte that ended it still counts
} @test

// A SysEx that overflowed and was ended by the next one's F0: the flag tells of the one that ended, and the next starts
// without it.
sysex_overflow_ended_by_the_next_sysex :: (t: *Test) {
    buffer: [2] u8;
    p := Midi_Parser.{ sysex_buffer = buffer };
    out: [4] Midi_Message;
    bytes := u8.[0xF0, 1, 2, 3, 0xF0, 4, 0xF7];
    count, used := parse(*p, bytes, out);
    require_equal(count, 1);
    expect_equal(out[0].sysex, u8.[1, 2]);
    expect(p.sysex_overflowed, "the first lost a byte");
    count = parse(*p, array_view(bytes, used), out);
    require_equal(count, 1);
    expect_equal(out[0].sysex, u8.[4]);
    expect(!p.sysex_overflowed, "the second lost nothing");
} @test

messages_split_across_calls :: (t: *Test) {
    p: Midi_Parser;
    a := parse_all(*p, u8.[0x91, 70]);
    expect_equal(a.count, 0);
    b := parse_all(*p, u8.[90]);
    require_equal(b.count, 1);
    expect_equal(b[0], midi_note_on(1, 70, 90));
} @test

encodes_with_and_without_running_status :: (t: *Test) {
    messages := Midi_Message.[midi_note_on(2, 0x30, 0x60), midi_note_on(2, 0x3C, 0x60), midi_system(.CLOCK), midi_note_on(2, 0x43, 0x40), midi_pitch_bend(0, -8192), midi_song_select(1), midi_pitch_bend(0, 8191)];
    out: [64] u8;
    n := 0;
    running: u8;
    for messages n += encode(it, array_view(out, n), *running);
    expect_equal(array_view(out, 0, n), u8.[0x92, 0x30, 0x60, 0x3C, 0x60, 0xF8, 0x43, 0x40, 0xE0, 0x00, 0x00, 0xF3, 0x01, 0xE0, 0x7F, 0x7F]);

    // Without running status, then parsed back: the same messages.
    n = 0;
    for messages n += encode(it, array_view(out, n));
    expect_equal(n, 3 + 3 + 1 + 3 + 3 + 2 + 3);
    p: Midi_Parser;
    back := parse_all(*p, array_view(out, 0, n));
    expect_equal(back.count, messages.count);
    for messages expect_equal(back[it_index], it);
} @test

encodes_sysex_and_refuses_short_buffers :: (t: *Test) {
    out: [6] u8;
    n := encode(midi_sysex(u8.[0x7E, 0x7F, 0x09, 0x01]), out);
    expect_equal(n, 6);
    expect_equal(out, u8.[0xF0, 0x7E, 0x7F, 0x09, 0x01, 0xF7]);
    expect_equal(encode(midi_sysex(u8.[1, 2, 3, 4, 5]), out), 0);
    expect_equal(encode(midi_note_on(0, 1, 2), array_view(out, 0, 2)), 0);
} @test

every_status_byte_round_trips :: (t: *Test) {
    // Each defined status byte with data 0x12 0x34 survives decoding and encoding.
    for status: 0x80..0xFF {
        m, ok := midi_message_from_bytes(cast(u8) status, 0x12, 0x34);
        undefined := status == 0xF0 || status == 0xF4 || status == 0xF5 || status == 0xF7 || status == 0xF9 || status == 0xFD;
        expect_equal(ok, !undefined, tprint("status %", status));
        if !ok continue;
        bytes, count := encode(m);
        expect_equal(cast(int) bytes[0], status);
        if count > 1 expect_equal(bytes[1], 0x12);
        if count > 2 expect_equal(bytes[2], 0x34);
    }
} @test
