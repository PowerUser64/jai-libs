#import "Basic";
#import "Extensions/Testing";
#import "midi";

bytes_of :: (messages: [] Midi_Message) -> [] u8 {
    out: [..] u8;
    out.allocator = temp;
    for messages {
        b, n := encode(it);
        for 0..n - 1 array_add(*out, b[it]);
    }
    return out;
}

// The Configuration Messages of M1-100-UM Appendix B, examples 1 to 3, byte for byte.
configuration_messages_match_the_spec :: (t: *Test) {
    expect_equal(bytes_of(mpe_configuration_messages(.LOWER, 15)), u8.[0xB0, 0x65, 0x00, 0xB0, 0x64, 0x06, 0xB0, 0x06, 0x0F]);
    expect_equal(bytes_of(mpe_configuration_messages(.LOWER, 7)), u8.[0xB0, 0x65, 0x00, 0xB0, 0x64, 0x06, 0xB0, 0x06, 0x07]);
    expect_equal(bytes_of(mpe_configuration_messages(.UPPER, 0)), u8.[0xBF, 0x65, 0x00, 0xBF, 0x64, 0x06, 0xBF, 0x06, 0x00]);
    expect_equal(bytes_of(mpe_pitch_bend_sensitivity_messages(3, 48)), u8.[0xB3, 0x65, 0x00, 0xB3, 0x64, 0x00, 0xB3, 0x06, 0x30]);
    // In MIDI 2.0, one registered controller, RPN 0x0006, with the count in the top 7 bits (M2-104-UM 7.4.7.1).
    u := to_ump(mpe_configuration_midi2(0, .UPPER, 15));
    expect_equal(u.words[0], 0x402F_0006);
    expect_equal(u.words[1], 0x1E00_0000);
    // ...which translates to the same three Control Changes, plus Data Entry LSB 0.
    out, n := midi2_to_midi1(mpe_configuration_midi2(0, .LOWER, 7));
    expect_equal(n, 4);
    expect_equal(bytes_of(array_view(out, 0, 3)), u8.[0xB0, 0x65, 0x00, 0xB0, 0x64, 0x06, 0xB0, 0x06, 0x07]);
} @test

zone :: (layout: Mpe_Layout, lower: bool) -> Mpe_Zone {
    l, u := mpe_zones(layout);
    return ifx lower then l else u;
}

// Appendix B's layouts, examples 1 to 6. Channels here start at 0, so the spec's channel 2 is 1.
zones_follow_the_specs_examples :: (t: *Test) {
    layout: Mpe_Layout;
    configure(*layout, 0, 15); // B.1: lower zone, members 2-16
    expect_equal(zone(layout, true), Mpe_Zone.{ .LOWER, 0, 1, 15, 15 });

    layout = .{};
    configure(*layout, 0, 7); // B.2: lower 2-8, upper off
    configure(*layout, 15, 0);
    expect_equal(zone(layout, true), Mpe_Zone.{ .LOWER, 0, 1, 7, 7 });
    expect_equal(zone(layout, false).member_count, 0);

    layout = .{};
    configure(*layout, 0, 7); // B.3: lower 2-8 and upper 9-15
    configure(*layout, 15, 7);
    expect_equal(zone(layout, true), Mpe_Zone.{ .LOWER, 0, 1, 7, 7 });
    expect_equal(zone(layout, false), Mpe_Zone.{ .UPPER, 15, 8, 14, 7 });
    z, manager := mpe_zone_of(layout, 15);
    expect(z == .UPPER && manager);
    z, manager = mpe_zone_of(layout, 8);
    expect(z == .UPPER && !manager);

    layout = .{};
    configure(*layout, 15, 15); // B.4: upper with 15 members, 1-15
    expect_equal(zone(layout, false), Mpe_Zone.{ .UPPER, 15, 0, 14, 15 });
    z, manager = mpe_zone_of(layout, 0);
    expect(z == .UPPER && !manager); // the unused lower manager is a member

    layout = .{};
    configure(*layout, 0, 7); // B.5: the upper zone's 11 members take
    configure(*layout, 15, 11); // channels from the lower zone, which keeps 3
    expect_equal(zone(layout, false), Mpe_Zone.{ .UPPER, 15, 4, 14, 11 });
    expect_equal(zone(layout, true), Mpe_Zone.{ .LOWER, 0, 1, 3, 3 });

    layout = .{};
    configure(*layout, 0, 7); // B.6: upper 14 leaves the lower zone
    configure(*layout, 15, 14); // nothing, and it is turned off
    expect_equal(zone(layout, true).member_count, 0);
    expect_equal(zone(layout, false), Mpe_Zone.{ .UPPER, 15, 1, 14, 14 });
    z, manager = mpe_zone_of(layout, 0);
    expect_equal(z, Mpe_Zone_Kind.NONE);

    expect(!configure(*layout, 3, 5)); // only channels 1 and 16 are managers
} @test

// M1-100-UM C.4 (sender) and C.6 (receiver).
pitch_bend_equations_match_the_spec :: (t: *Test) {
    expect_equal(mpe_pitch_bend_value(7, 48), 9387);
    expect_equal(mpe_pitch_bend_value(2, 2), 16383);
    expect_equal(mpe_pitch_bend_value(0, 48), 8192);
    expect_equal(mpe_pitch_bend_value(-48, 48), 0);
    expect_near(mpe_pitch_bend_semitones(16383, 2), 2.0, 1.0e-12);
    expect_near(mpe_pitch_bend_semitones(9387, 48), 7.0, 0.005); // "7 semitones": 7.0028
} @test

receiver_tracks_zones_and_per_note_expression :: (t: *Test) {
    r: Mpe_Receiver;
    change: Mpe_Change;
    for mpe_configuration_messages(.LOWER, 15) change = receive(*r, it);
    expect_equal(change.kind, Mpe_Change_Kind.ZONES);
    expect_equal(r.layout, MPE_DEFAULT_LAYOUT);
    expect_equal(r.channels[0].sensitivity, 2.0); // defaults after a Configuration Message (2.2.5)
    expect_equal(r.channels[5].sensitivity, 48.0);

    // The spec's C.6: manager bend +2 (16383 at 2 semitones) and member bend +7 (9387 at 48): 9 in all.
    receive(*r, midi_pitch_bend(0, 16383 - 8192));
    change = receive(*r, midi_pitch_bend(2, 9387 - 8192));
    expect(change.kind == .PITCH_BEND && change.zone == .LOWER && !change.is_manager);
    receive(*r, midi_channel_pressure(2, 127));
    receive(*r, midi_control_change(2, .BRIGHTNESS, 0));
    receive(*r, midi_channel_pressure(0, 64));
    change = receive(*r, midi_note_on(2, 60, 100));
    expect_equal(change.kind, Mpe_Change_Kind.NOTE_ON);
    e := mpe_expression(r, 2);
    expect_near(e.pitch_bend, 9.0, 0.005);
    expect_equal(e.pressure, 1.0);
    expect_equal(e.timbre, 0.0);
    expect_near(e.manager_pressure, 64.0 / 127.0, 1.0e-12);
    // Another member's bend doesn't touch this note.
    receive(*r, midi_pitch_bend(3, -8192));
    expect_near(mpe_expression(r, 2).pitch_bend, 9.0, 0.005);

    // Sensitivity sent to one member applies to all of the zone's members.
    for mpe_pitch_bend_sensitivity_messages(4, 24) change = receive(*r, it);
    expect_equal(change.kind, Mpe_Change_Kind.SENSITIVITY);
    expect_equal(r.channels[9].sensitivity, 24.0);
    expect_equal(r.channels[0].sensitivity, 2.0);
    expect_near(mpe_expression(r, 3).pitch_bend, -24.0 * 8192.0 / 8191.0 + 2.0, 1.0e-9);

    change = receive(*r, midi_note_on(2, 60, 0));
    expect_equal(change.kind, Mpe_Change_Kind.NOTE_OFF);

    // A new configuration resets every channel.
    for mpe_configuration_messages(.UPPER, 3) receive(*r, it);
    expect_equal(r.channels[2].bend, 0);
    expect_equal(r.channels[13].sensitivity, 48.0);
    expect_equal(r.channels[15].sensitivity, 2.0);
    expect_equal(r.layout, Mpe_Layout.{ lower_members = 11, upper_members = 3 });
} @test

allocator_spreads_notes_and_reuses_a_keys_channel :: (t: *Test) {
    a := Mpe_Channel_Allocator.{ layout = .{ lower_members = 3 } };
    c1 := allocate_channel(*a, 60);
    c2 := allocate_channel(*a, 62);
    c3 := allocate_channel(*a, 64);
    expect_equal(c1, 1);
    expect_equal(c2, 2);
    expect_equal(c3, 3);
    release_channel(*a, c2);
    release_channel(*a, c1);
    expect_equal(allocate_channel(*a, 60), 1); // the channel that last played 60
    expect_equal(allocate_channel(*a, 70), 2); // the only free one
    expect_equal(allocate_channel(*a, 72), 3); // all hold one note: the one released longest ago (never)
    empty: Mpe_Channel_Allocator;
    expect_equal(allocate_channel(*empty, 60), -1);
} @test
