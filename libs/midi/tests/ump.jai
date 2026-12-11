#import "Basic";
#import "Extensions/Testing";
#import "midi";

Scale_Row :: struct {
    from: u32;
    to: u32;
}

// M2-115-U v1.0.2, Tables 5, 6 and 7 (Min-Center-Max upscaling), and M2-104-UM D.1.3's numerical examples.
min_center_max_upscaling_matches_the_spec :: (t: *Test) {
    SEVEN_TO_16 :: Scale_Row.[.{ 0, 0x0000 }, .{ 5, 0x0A00 }, .{ 30, 0x3C00 }, .{ 32, 0x4000 }, .{ 64, 0x8000 }, .{ 70, 0x8C30 }, .{ 96, 0xC104 }, .{ 120, 0xF1C7 }, .{ 127, 0xFFFF },
                              .{ 10, 0x1400 }, .{ 87, 0xAEBA }, .{ 1, 0x0200 }];
    SEVEN_TO_32 :: Scale_Row.[.{ 0, 0x00000000 }, .{ 5, 0x0A000000 }, .{ 30, 0x3C000000 }, .{ 32, 0x40000000 }, .{ 64, 0x80000000 }, .{ 70, 0x8C30C30C }, .{ 96, 0xC1041041 }, .{ 120, 0xF1C71C71 }, .{ 127, 0xFFFFFFFF }];
    SIXTEEN_TO_32 :: Scale_Row.[.{ 0, 0x00000000 }, .{ 5, 0x00050000 }, .{ 30, 0x001E0000 }, .{ 16384, 0x40000000 }, .{ 32768, 0x80000000 }, .{ 40000, 0x9C403880 }, .{ 49152, 0xC0008001 }, .{ 65000, 0xFDE8FBD1 }, .{ 65535, 0xFFFFFFFF }];
    for SEVEN_TO_16 expect_equal(midi_scale_up(it.from, 7, 16), it.to, tprint("7 to 16: %", it.from));
    for SEVEN_TO_32 expect_equal(midi_scale_up(it.from, 7, 32), it.to, tprint("7 to 32: %", it.from));
    for SIXTEEN_TO_32 expect_equal(midi_scale_up(it.from, 16, 32), it.to, tprint("16 to 32: %", it.from));
    // Either side of the centre, where the rule switches from shifting to bit repetition (M2-115-U 3.3): just below,
    // the value shifted; just above, the value's bits and then its low bits (all but the top one) repeated to fill
    // the width, cut off at the end. For 65 to 32 bits: 1000001 000001 000001 000001 000001 0, 0x82082082. The table
    // rows above (70 and 96, say) follow from the same description.
    CENTRE :: struct { value: u32; from: int; to: int; want: u32; }
    for CENTRE.[
        .{ 63, 7, 16, 0x7E00 }, .{ 65, 7, 16, 0x8208 },
        .{ 63, 7, 32, 0x7E00_0000 }, .{ 65, 7, 32, 0x8208_2082 },
        .{ 8191, 14, 32, 0x7FFC_0000 }, .{ 8193, 14, 32, 0x8004_0020 },
        .{ 32767, 16, 32, 0x7FFF_0000 }, .{ 32769, 16, 32, 0x8001_0002 },
    ] expect_equal(midi_scale_up(it.value, it.from, it.to), it.want, tprint("% bits to %: %", it.from, it.to, it.value));
    // 1 bit: on is all ones (M2-115-U 3.3).
    expect_equal(midi_scale_up(1, 1, 16), 0xFFFF);
    expect_equal(midi_scale_up(0, 1, 16), 0);
} @test

// M2-115-U Table 8 and M2-104-UM D.1.4; and the core rule that scaling down an upscaled value gives it back.
downscaling_matches_the_spec_and_inverts :: (t: *Test) {
    SIXTEEN_TO_7 :: Scale_Row.[.{ 5120, 10 }, .{ 32768, 64 }, .{ 44730, 87 }, .{ 65535, 127 }, .{ 0x1400, 0x0A }, .{ 0xAEBA, 0x57 }];
    for SIXTEEN_TO_7 expect_equal(midi_scale_down(it.from, 16, 7), it.to);
    for v: 0..127 expect_equal(midi_scale_down(midi_scale_up(cast(u32) v, 7, 32), 32, 7), cast(u32) v);
    for v: 0..16383 if midi_scale_down(midi_scale_up(cast(u32) v, 14, 32), 32, 14) != cast(u32) v {
        expect(false, tprint("14 bits: %", v));
        break;
    }
    for v: 0..127 expect_equal(midi_scale_down(midi_scale_up(cast(u32) v, 7, 16), 16, 7), cast(u32) v);
    // Upscaling is monotonic.
    previous: u32 = 0;
    for v: 1..16383 {
        x := midi_scale_up(cast(u32) v, 14, 32);
        if x <= previous {
            expect(false, tprint("not increasing at %", v));
            break;
        }
        previous = x;
    }
} @test

// M2-115-U section 4: Table 9 (zero extension) and Table 10 (rounding).
zero_extension_matches_the_spec :: (t: *Test) {
    UP :: Scale_Row.[.{ 10, 5120 }, .{ 64, 32768 }, .{ 87, 44544 }, .{ 127, 65024 }];
    for UP expect_equal(midi_zero_extend(it.from, 7, 16), it.to);
    expect_equal(midi_scale_down_rounded(5120, 16, 7), 10);
    expect_equal(midi_scale_down_rounded(5631, 16, 7), 11);
    expect_equal(midi_scale_down_rounded(0xFFFF, 16, 7), 127); // rounds up past the top, then clamps
    expect(uses_zero_extension(true, 0) && uses_zero_extension(true, 31) && !uses_zero_extension(true, 32) && !uses_zero_extension(false, 0));
} @test

// Message Type sizes, M2-104-UM Table 4.
packet_sizes_follow_the_message_type :: (t: *Test) {
    SIZES :: int.[1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4];
    for SIZES expect_equal(ump_word_count((cast(u32) it_index) << 28), it);
    words := u32.[0x2090_3C64, 0x4091_3C00, 0xC104_0000, 0x10F8_0000, 0x5000_0000, 1, 2, 3, 0x0000_0000]; // the last is a utility NOOP
    got: [..] Ump;
    got.allocator = temp;
    for ump_packets(words) array_add(*got, it);
    expect_equal(got.count, 5);
    expect_equal(ump_type(got[1]), Ump_Type.MIDI2_CHANNEL_VOICE);
    expect_equal(got[1].words[1], 0xC104_0000);
    expect_equal(ump_type(got[3]), Ump_Type.DATA_128);
    expect_equal(got[3].words[3], 3);
    cut := u32.[0x4091_3C00];
    n := 0;
    for ump_packets(cut) n += 1;
    expect_equal(n, 0);
} @test

// MIDI 1.0 messages in UMP: M2-104-UM Tables 27 and 28.
midi1_in_ump :: (t: *Test) {
    u, ok := to_ump(midi_note_on(2, 60, 100), group = 5);
    expect(ok);
    expect_equal(u.words[0], 0x2592_3C64);
    u, ok = to_ump(midi_pitch_bend(15, 8191), group = 0);
    expect_equal(u.words[0], 0x20EF_7F7F);
    u, ok = to_ump(midi_song_position(0x3FFF), group = 1);
    expect_equal(u.words[0], 0x11F2_7F7F);
    u, ok = to_ump(midi_system(.CLOCK), group = 15);
    expect_equal(u.words[0], 0x1FF8_0000);
    _, ok = to_ump(midi_sysex(u8.[1]));
    expect(!ok);

    m, group, back := ump_to_midi1(.{ .[0x2592_3C64, 0, 0, 0] });
    expect(back);
    expect_equal(group, 5);
    expect_equal(m, midi_note_on(2, 60, 100));
    _, _, back = ump_to_midi1(.{ .[0x20F8_0000, 0, 0, 0] }); // type 2 with a system status
    expect(!back);
} @test

// MIDI 2.0 channel voice formats, M2-104-UM Table 30, hand-assembled.
midi2_channel_voice_formats :: (t: *Test) {
    Case :: struct {
        m: Midi2_Message;
        w0: u32;
        w1: u32;
    }
    cases := Case.[
        .{ midi2_note_on(1, 2, 60, 0xC104), 0x4192_3C00, 0xC104_0000 },
        .{ midi2_note_on(0, 0, 61, 0x8000, .PITCH_7_9, pitch_7_9(61.5)), 0x4090_3D03, 0x8000_7B00 },
        .{ midi2_note_off(3, 4, 62, 0x1234), 0x4384_3E00, 0x1234_0000 },
        .{ midi2_per_note(.POLY_PRESSURE, 0, 5, 63, 0xDEADBEEF), 0x40A5_3F00, 0xDEADBEEF },
        .{ midi2_per_note_controller(0, 6, 64, 3, pitch_7_25(64)), 0x4006_4003, 0x8000_0000 },
        .{ midi2_per_note_controller(0, 6, 64, 200, 7, assignable = true), 0x4016_40C8, 7 },
        .{ midi2_per_note_management(0, 7, 65, detach = true, reset = true), 0x40F7_4103, 0 },
        .{ midi2_control_change(0, 8, 7, 0x8000_0000), 0x40B8_0700, 0x8000_0000 },
        .{ midi2_controller(.REGISTERED_CONTROLLER, 0, 9, 0, 6, 15 << 25), 0x4029_0006, 0x1E00_0000 },
        .{ midi2_controller(.ASSIGNABLE_CONTROLLER, 0, 9, 0x12, 0x34, 1), 0x4039_1234, 1 },
        .{ midi2_controller(.RELATIVE_REGISTERED_CONTROLLER, 0, 9, 0, 0, cast,no_check(u32) cast(s32) -2), 0x4049_0000, 0xFFFF_FFFE },
        .{ midi2_controller(.RELATIVE_ASSIGNABLE_CONTROLLER, 0, 9, 1, 2, 3), 0x4059_0102, 3 },
        .{ midi2_program_change(0, 10, 42), 0x40CA_0000, 0x2A00_0000 },
        .{ midi2_program_change(0, 10, 42, bank = 0x81), 0x40CA_0001, 0x2A00_0101 },
        .{ midi2_channel_pressure(0, 11, 0x4000_0000), 0x40DB_0000, 0x4000_0000 },
        .{ midi2_pitch_bend(0, 12, MIDI2_BEND_CENTER), 0x40EC_0000, 0x8000_0000 },
        .{ midi2_per_note(.PER_NOTE_PITCH_BEND, 0, 13, 66, 0x9000_0000), 0x406D_4200, 0x9000_0000 },
    ];
    for cases {
        u := to_ump(it.m);
        expect_equal(u.words[0], it.w0, tprint("case % word 0", it_index));
        expect_equal(u.words[1], it.w1, tprint("case % word 1", it_index));
        back, ok := ump_to_midi2(u);
        expect(ok);
        expect_equal(back, it.m);
    }
    expect_equal(relative_value(cases[10].m), -2);
    expect_near(pitch_7_9_to_note(pitch_7_9(61.5)), 61.5, 0);
    expect_near(pitch_7_25_to_note(pitch_7_25(60.25)), 60.25, 0);
    _, ok := ump_to_midi2(.{ .[0x4070_0000, 0, 0, 0] }); // status 7 is reserved
    expect(!ok);
} @test

// M2-104-UM Appendix E.2, Figure 114: GM2 System On (7E 7F 09 03) in one Complete packet; and Figure 113: 21 bytes
// as Start, Continue, Continue, End with 6, 6, 6 and 3 bytes.
sysex7_packets_match_the_spec :: (t: *Test) {
    out: [8] Ump;
    n := sysex7_to_umps(u8.[0x7E, 0x7F, 0x09, 0x03], out, group = 2);
    expect_equal(n, 1);
    expect_equal(out[0].words[0], 0x3204_7E7F);
    expect_equal(out[0].words[1], 0x0903_0000);

    data: [21] u8;
    for *data it.* = cast(u8) (it_index + 1);
    n = sysex7_to_umps(data, out);
    require_equal(n, 4);
    STATUS :: u32.[0x16, 0x26, 0x26, 0x33];
    for 0..3 expect_equal((out[it].words[0] >> 16) & 0xFF, STATUS[it]);
    expect_equal(out[0].words[0], 0x3016_0102);
    expect_equal(out[0].words[1], 0x0304_0506);
    expect_equal(out[3].words[0], 0x3033_1314);
    expect_equal(out[3].words[1], 0x1500_0000);
    expect_equal(sysex7_to_umps(data, array_view(out, 0, 3)), 0);

    buffer: [32] u8;
    a := Sysex7_Assembler.{ buffer = buffer };
    for 0..n - 1 {
        complete, got := add(*a, out[it]);
        expect_equal(complete, it == n - 1);
        if complete expect_equal(got, data);
    }
    // Empty SysEx: one Complete packet with no bytes.
    n = sysex7_to_umps(.[], out);
    expect_equal(n, 1);
    expect_equal(out[0].words[0], 0x3000_0000);
} @test

// Default translation, M2-104-UM D.3: MIDI 1.0 to 2.0.
translates_midi1_to_midi2 :: (t: *Test) {
    tr := Midi1_To_Midi2.{ group = 3 };
    m, ok := translate(*tr, midi_note_on(1, 60, 1));
    expect(ok);
    expect_equal(m, midi2_note_on(3, 1, 60, 0x0200)); // "MIDI Velocity = 0x01: translates to 0x0200"
    m, ok = translate(*tr, midi_note_on(1, 60, 0));
    expect_equal(m, midi2_note_off(3, 1, 60, 0)); // velocity 0 is Note Off
    m, ok = translate(*tr, midi_pitch_bend(1, 0));
    expect_equal(m.value, 0x8000_0000);
    m, ok = translate(*tr, midi_pitch_bend(1, 8191));
    expect_equal(m.value, 0xFFFF_FFFF);
    m, ok = translate(*tr, midi_control_change(1, .VOLUME, 64));
    expect_equal(m, midi2_control_change(3, 1, 7, 0x8000_0000));
    m, ok = translate(*tr, midi_channel_pressure(1, 127));
    expect_equal(m.value, 0xFFFF_FFFF);

    // RPN 0 0 (Pitch Bend Sensitivity) = 12 semitones 50 cents: held until CC 38, then zero-extended.
    for Midi_Message.[midi_control_change(1, .RPN_MSB, 0), midi_control_change(1, .RPN_LSB, 0), midi_control_change(1, .DATA_ENTRY, 12)] {
        _, sent := translate(*tr, it);
        expect(!sent);
    }
    m, ok = translate(*tr, midi_control_change(1, .DATA_ENTRY_LSB, 50));
    expect(ok);
    expect_equal(m, midi2_controller(.REGISTERED_CONTROLLER, 3, 1, 0, 0, (12 << 25) | (50 << 18)));

    // An NRPN with only Data Entry MSB is sent when the next parameter number arrives; Min-Center-Max scaling.
    translate(*tr, midi_control_change(2, .NRPN_MSB, 1));
    translate(*tr, midi_control_change(2, .NRPN_LSB, 2));
    _, ok = translate(*tr, midi_control_change(2, .DATA_ENTRY, 127));
    expect(!ok);
    m, ok = translate(*tr, midi_control_change(2, .NRPN_MSB, 5));
    expect(ok);
    expect_equal(m, midi2_controller(.ASSIGNABLE_CONTROLLER, 3, 2, 1, 2, midi_scale_up(127 << 7, 14, 32)));

    // The null function is never sent.
    translate(*tr, midi_control_change(4, .RPN_MSB, 0x7F));
    translate(*tr, midi_control_change(4, .RPN_LSB, 0x7F));
    translate(*tr, midi_control_change(4, .DATA_ENTRY, 3));
    _, ok = translate(*tr, midi_control_change(4, .DATA_ENTRY_LSB, 3));
    expect(!ok);

    // Program Change carries Bank Select; without one, Bank Valid is 0.
    m, ok = translate(*tr, midi_program_change(5, 9));
    expect_equal(m, midi2_program_change(3, 5, 9));
    _, ok = translate(*tr, midi_control_change(5, .BANK_SELECT, 1));
    expect(!ok);
    translate(*tr, midi_control_change(5, .BANK_SELECT_LSB, 2));
    m, ok = translate(*tr, midi_program_change(5, 9));
    expect_equal(m, midi2_program_change(3, 5, 9, bank = 130));

    _, ok = translate(*tr, midi_system(.START));
    expect(!ok);
} @test

// Default translation, M2-104-UM D.2: MIDI 2.0 to 1.0.
translates_midi2_to_midi1 :: (t: *Test) {
    out, n := midi2_to_midi1(midi2_note_on(0, 1, 60, 0x0100));
    expect_equal(n, 1);
    expect_equal(out[0], midi_note_on(1, 60, 1)); // 0 becomes 1, so it isn't a Note Off
    out, n = midi2_to_midi1(midi2_note_on(0, 1, 60, 0xAEBA));
    expect_equal(out[0].velocity, 87);
    out, n = midi2_to_midi1(midi2_pitch_bend(0, 1, 0xFFFF_FFFF));
    expect_equal(out[0].bend, 8191);
    out, n = midi2_to_midi1(midi2_controller(.REGISTERED_CONTROLLER, 0, 2, 0, 0, (12 << 25) | (50 << 18) | 0x2_0000));
    require_equal(n, 4);
    expect_equal(out[0], midi_control_change(2, .RPN_MSB, 0));
    expect_equal(out[1], midi_control_change(2, .RPN_LSB, 0));
    expect_equal(out[2], midi_control_change(2, .DATA_ENTRY, 12));
    expect_equal(out[3], midi_control_change(2, .DATA_ENTRY_LSB, 51)); // the noise below rounds up
    out, n = midi2_to_midi1(midi2_controller(.ASSIGNABLE_CONTROLLER, 0, 2, 3, 4, 0xFFFF_FFFF));
    expect_equal(out[0], midi_control_change(2, .NRPN_MSB, 3));
    expect_equal(out[1], midi_control_change(2, .NRPN_LSB, 4));
    expect_equal(out[2].value, 127);
    expect_equal(out[3].value, 127);
    out, n = midi2_to_midi1(midi2_program_change(0, 3, 7, bank = 130));
    require_equal(n, 3);
    expect_equal(out[0], midi_control_change(3, .BANK_SELECT, 1));
    expect_equal(out[1], midi_control_change(3, .BANK_SELECT_LSB, 2));
    expect_equal(out[2], midi_program_change(3, 7));
    _, n = midi2_to_midi1(midi2_per_note(.PER_NOTE_PITCH_BEND, 0, 0, 60, 0));
    expect_equal(n, 0);

    // MIDI 1.0 -> 2.0 -> 1.0 gives the original for every 7-bit value (D.1.2).
    tr: Midi1_To_Midi2;
    for v: 0..127 {
        for original: Midi_Message.[midi_note_on(0, 60, max(v, 1)), midi_control_change(0, .MODULATION, v), midi_channel_pressure(0, v), midi_poly_pressure(0, 60, v), midi_pitch_bend(0, v * 128 - 8192)] {
            two, ok := translate(*tr, original);
            expect(ok);
            back, count := midi2_to_midi1(two);
            expect_equal(count, 1);
            expect_equal(back[0], original);
        }
    }
} @test
