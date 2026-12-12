#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "testkit";
#import "midi";
#load "fixtures/expected.jai";

// The variable-length quantity table of the SMF specification.
vlq_matches_the_specs_table :: (t: *Test) {
    Row :: struct {
        value: u32;
        bytes: [] u8;
    }
    TABLE :: Row.[
        .{ 0x00000000, .[0x00] },
        .{ 0x00000040, .[0x40] },
        .{ 0x0000007F, .[0x7F] },
        .{ 0x00000080, .[0x81, 0x00] },
        .{ 0x00002000, .[0xC0, 0x00] },
        .{ 0x00003FFF, .[0xFF, 0x7F] },
        .{ 0x00004000, .[0x81, 0x80, 0x00] },
        .{ 0x00100000, .[0xC0, 0x80, 0x00] },
        .{ 0x001FFFFF, .[0xFF, 0xFF, 0x7F] },
        .{ 0x00200000, .[0x81, 0x80, 0x80, 0x00] },
        .{ 0x08000000, .[0xC0, 0x80, 0x80, 0x00] },
        .{ 0x0FFFFFFF, .[0xFF, 0xFF, 0xFF, 0x7F] },
    ];
    for TABLE {
        out: [4] u8;
        n := vlq_encode(it.value, out);
        expect_equal(array_view(out, 0, n), it.bytes);
        value, count := vlq_decode(it.bytes);
        expect_equal(value, it.value);
        expect_equal(count, it.bytes.count);
    }
    out: [4] u8;
    expect_equal(vlq_encode(0x1000_0000, out), 0);
    _, count := vlq_decode(u8.[0x81, 0x80]);
    expect_equal(count, 0);
    _, count = vlq_decode(u8.[0x81, 0x80, 0x80, 0x80, 0x00]);
    expect_equal(count, -1);
} @test

// The format 0 example from the appendix of SMF 1.0: a 4/4 bar at 120 bpm, 96 ticks per quarter, with running
// status (00 3C 60, 00 81 43 40...).
SPEC_FORMAT_0 :: u8.[
    0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
    0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x3B,
    0x00, 0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08,
    0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,
    0x00, 0xC0, 0x05,
    0x00, 0xC1, 0x2E,
    0x00, 0xC2, 0x46,
    0x00, 0x92, 0x30, 0x60,
    0x00, 0x3C, 0x60,
    0x60, 0x91, 0x43, 0x40,
    0x60, 0x90, 0x4C, 0x20,
    0x81, 0x40, 0x82, 0x30, 0x40,
    0x00, 0x3C, 0x40,
    0x00, 0x81, 0x43, 0x40,
    0x00, 0x80, 0x4C, 0x40,
    0x00, 0xFF, 0x2F, 0x00,
];

reads_the_specs_format_0_example :: (t: *Test) {
    smf, error := read_smf(SPEC_FORMAT_0);
    defer free_smf(*smf);
    require_equal(error.kind, Smf_Error_Kind.NONE);
    expect_equal(smf.format, Smf_Format.FORMAT_0);
    expect_equal(smf.division.ticks_per_quarter, 96);
    require_equal(smf.tracks.count, 1);
    e := smf.tracks[0].events;
    require_equal(e.count, 14);
    expect_equal(e[0].meta, Smf_Meta.TIME_SIGNATURE);
    expect_equal(e[0].time_signature, Smf_Time_Signature.{ 4, 2, 24, 8 });
    expect_equal(e[1].tempo, 500_000);
    expect_equal(e[2].message, midi_program_change(0, 5));
    expect_equal(e[4].message, midi_program_change(2, 70));
    expect_equal(e[6].message, midi_note_on(2, 60, 96)); // by running status
    expect_equal(e[7].tick, 96);
    expect_equal(e[7].message, midi_note_on(1, 67, 64));
    expect_equal(e[8].tick, 192);
    expect_equal(e[9].tick, 384);
    expect_equal(e[9].message, midi_note_off(2, 48, 64));
    expect_equal(e[11].message, midi_note_off(1, 67, 64));
    expect_equal(e[13].meta, Smf_Meta.END_OF_TRACK);
    expect_equal(e[13].tick, 384);

    // Writing it again with running status gives the spec's bytes exactly.
    bytes := write_smf(smf);
    defer array_free(bytes);
    expect_equal(bytes, SPEC_FORMAT_0);

    map := make_tempo_map(smf);
    defer free_tempo_map(*map);
    expect_equal(ticks_to_seconds(map, 384), 2.0); // four quarters at 120 bpm
} @test

describe :: (e: Smf_Event) -> string {
    if e.kind == .SYSEX {
        b: String_Builder;
        append(*b, "sysex");
        for e.message.sysex print_to_builder(*b, " %", formatInt(it, base = 16, minimum_digits = 2));
        return builder_to_string(*b,, temp);
    }
    if e.kind == .META {
        if e.meta == {
            case .TEMPO; return tprint("tempo %", e.tempo);
            case .TIME_SIGNATURE;
                ts := e.time_signature;
                return tprint("time_signature % % % %", ts.numerator, denominator(ts), ts.clocks_per_click, ts.thirty_seconds_per_quarter);
            case .KEY_SIGNATURE; return tprint("key_signature % %", e.key_signature.sharps, cast(int) e.key_signature.minor);
            case .SEQUENCE_NUMBER; return tprint("sequence_number %", e.number);
            case .TRACK_NAME; return tprint("track_name %", meta_text(e));
            case .INSTRUMENT_NAME; return tprint("instrument_name %", meta_text(e));
            case .MARKER; return tprint("marker %", meta_text(e));
            case .LYRIC; return tprint("lyric %", meta_text(e));
            case .END_OF_TRACK; return "end_of_track";
        }
        return tprint("meta %", e.meta);
    }
    m := e.message;
    if m.kind == {
        case .NOTE_ON; return tprint("note_on % % %", m.channel, m.key, m.velocity);
        case .NOTE_OFF; return tprint("note_off % % %", m.channel, m.key, m.velocity);
        case .CONTROL_CHANGE; return tprint("control_change % % %", m.channel, cast(int) m.controller, m.value);
        case .PROGRAM_CHANGE; return tprint("program_change % %", m.channel, m.program);
        case .PITCH_BEND; return tprint("pitch_bend % %", m.channel, m.bend);
        case .CHANNEL_PRESSURE; return tprint("channel_pressure % %", m.channel, m.pressure);
        case .POLY_PRESSURE; return tprint("poly_pressure % % %", m.channel, m.key, m.pressure);
    }
    return tprint("%", m.kind);
}

// Files written by mido, an independent library, read back as mido reads them: every event, tick and time.
reads_files_mido_wrote :: (t: *Test) {
    for fixture: FIXTURES {
        smf, error := load_smf(tprint("%fixtures/%", #filepath, fixture.file));
        defer free_smf(*smf);
        require_equal(error.kind, Smf_Error_Kind.NONE);
        expect_equal(cast(int) smf.format, fixture.format);
        expect_equal(cast(int) smf.division.ticks_per_quarter, fixture.ticks_per_quarter);
        require_equal(smf.tracks.count, fixture.tracks);

        maps: [..] Smf_Tempo_Map;
        maps.allocator = temp;
        for 0..smf.tracks.count - 1 array_add(*maps, make_tempo_map(smf, ifx smf.format == .FORMAT_2 then it else -1));
        defer for *maps free_tempo_map(it);

        index := 0;
        last_seconds: float64 = 0;
        for track, ti: smf.tracks {
            for track.events {
                require(index < fixture.events.count, tprint("% has more events than mido saw", fixture.file));
                want := fixture.events[index];
                index += 1;
                expect_equal(ti, want.track);
                expect_equal(it.tick, want.tick, tprint("% event %", fixture.file, index));
                expect_equal(describe(it), want.text);
                seconds := ticks_to_seconds(maps[ti], cast(float64) it.tick);
                expect_near(seconds, want.seconds, 1.0e-9);
                expect_near(seconds_to_ticks(maps[ti], seconds), cast(float64) it.tick, 1.0e-6);
                last_seconds = max_or_nan(last_seconds, seconds);
            }
        }
        expect_equal(index, fixture.events.count);
        if smf.format != .FORMAT_2 expect_near(last_seconds, fixture.length_seconds, 1.0e-9);
    }
} @test

// A file written here, read back, gives the same events; and a file read here and written again reads the same.
round_trips_the_fixtures :: (t: *Test) {
    for fixture: FIXTURES {
        smf, error := load_smf(tprint("%fixtures/%", #filepath, fixture.file));
        defer free_smf(*smf);
        require_equal(error.kind, Smf_Error_Kind.NONE);
        for running: bool.[false, true] {
            bytes, write_error := write_smf(smf, .{ running_status = running });
            defer array_free(bytes);
            expect_equal(write_error.kind, Smf_Error_Kind.NONE);
            back, back_error := read_smf(bytes);
            defer free_smf(*back);
            require_equal(back_error.kind, Smf_Error_Kind.NONE);
            require_equal(back.tracks.count, smf.tracks.count);
            for track, ti: smf.tracks {
                require_equal(back.tracks[ti].events.count, track.events.count);
                for track.events {
                    other := back.tracks[ti].events[it_index];
                    expect_equal(other.tick, it.tick);
                    expect_equal(describe(other), describe(it));
                }
            }
            // mido writes running status too, so with it the bytes are mido's exactly.
            if running {
                original, _ := read_entire_file(tprint("%fixtures/%", #filepath, fixture.file),, temp);
                expect_equal(cast(string) bytes, original, fixture.file);
            }
        }
    }
} @test

builds_and_writes_a_file :: (t: *Test) {
    smf := make_smf(.FORMAT_1, 480);
    defer free_smf(*smf);
    tempo := add_track(*smf);
    add(tempo, smf_tempo_event(0, smf_tempo_from_bpm(100)));
    add(tempo, smf_time_signature_event(0, 6, 8));
    add(tempo, smf_key_signature_event(0, -3, minor = true));
    melody := add_track(*smf);
    add(melody, smf_text_event(0, .TRACK_NAME, "Tune"));
    // Added out of order: written sorted by tick, stable at equal ticks.
    add_note(melody, 480, 480, 0, 64, 90);
    add_note(melody, 0, 480, 0, 60, 100);
    add(melody, smf_midi_event(0, midi_sysex(u8.[0x7E, 0x7F, 0x09, 0x01])));

    bytes := write_smf(smf);
    defer array_free(bytes);
    back, error := read_smf(bytes);
    defer free_smf(*back);
    require_equal(error.kind, Smf_Error_Kind.NONE);
    t0 := back.tracks[0].events;
    expect_equal(t0[0].tempo, 600_000);
    expect_equal(t0[1].time_signature, Smf_Time_Signature.{ 6, 3, 24, 8 });
    expect_equal(t0[2].key_signature, Smf_Key_Signature.{ -3, true });
    t1 := back.tracks[1].events;
    TEXT :: string.["track_name Tune", "note_on 0 60 100", "sysex 7e 7f 09 01", "note_on 0 64 90", "note_off 0 60 64", "note_off 0 64 64", "end_of_track"];
    TICKS :: int.[0, 0, 0, 480, 480, 960, 960];
    require_equal(t1.count, TEXT.count);
    for TEXT {
        expect_equal(describe(t1[it_index]), it);
        expect_equal(t1[it_index].tick, TICKS[it_index]);
    }
    // After the SysEx the status byte is written again: delta 480 (83 60), then 90 40 5A.
    expect(contains(cast(string) bytes, cast(string) u8.[0x83, 0x60, 0x90, 0x40, 0x5A]));
} @test

// An SMPTE division: 25 frames a second, 40 ticks a frame, so a tick is a millisecond whatever the tempo.
smpte_division_counts_real_time :: (t: *Test) {
    bytes := u8.[
        0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0xE7, 0x28,
        0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x14,
        0x00, 0xFF, 0x51, 0x03, 0x0F, 0x42, 0x40, // a tempo of 1 s per quarter, which doesn't apply
        0x00, 0x90, 0x3C, 0x40,
        0x87, 0x68, 0x80, 0x3C, 0x40, // 1000 ticks later
        0x00, 0xFF, 0x2F, 0x00,
    ];
    smf, error := read_smf(bytes);
    defer free_smf(*smf);
    require_equal(error.kind, Smf_Error_Kind.NONE);
    expect(is_smpte(smf.division));
    expect_equal(smf.division.frames_per_second, 25);
    expect_equal(smf.division.ticks_per_frame, 40);
    map := make_tempo_map(smf);
    defer free_tempo_map(*map);
    expect_equal(smf.tracks[0].events[2].tick, 1000);
    expect_near(ticks_to_seconds(map, 1000), 1.0, 1.0e-12);
    again := write_smf(smf);
    defer array_free(again);
    expect_equal(again, bytes);

    // 30 drop-frame (stored as -29) runs at 29.97 frames a second.
    drop := Smf_Division.{ frames_per_second = 29, ticks_per_frame = 100 };
    expect_near(seconds_per_tick(drop, 500_000), 1001.0 / 3_000_000.0, 1.0e-15);
} @test

tempo_map_follows_changes :: (t: *Test) {
    smf := make_smf(.FORMAT_1, 100);
    defer free_smf(*smf);
    track := add_track(*smf);
    add(track, smf_tempo_event(200, 250_000)); // 240 bpm from tick 200
    add(track, smf_tempo_event(0, 1_000_000)); // 60 bpm from the start
    add(track, smf_tempo_event(500, 2_000_000));
    map := make_tempo_map(smf);
    defer free_tempo_map(*map);
    // 200 ticks at 10 ms, 300 at 2.5 ms, then 20 ms.
    expect_near(ticks_to_seconds(map, 200), 2.0, 1.0e-12);
    expect_near(ticks_to_seconds(map, 500), 2.75, 1.0e-12);
    expect_near(ticks_to_seconds(map, 600), 4.75, 1.0e-12);
    expect_near(seconds_to_ticks(map, 2.75), 500, 1.0e-9);
    expect_near(seconds_to_ticks(map, 1.0), 100, 1.0e-9);
    expect_equal(tempo_at(map, 499), 250_000);
    // No tempo at all: 120 bpm.
    empty := make_smf();
    defer free_smf(*empty);
    plain := make_tempo_map(empty);
    defer free_tempo_map(*plain);
    expect_near(ticks_to_seconds(plain, 480), 0.5, 1.0e-12);
} @test

reports_bad_files :: (t: *Test) {
    Case :: struct {
        bytes: [] u8;
        kind: Smf_Error_Kind;
    }
    CASES :: Case.[
        .{ .[0x52, 0x49, 0x46, 0x46], .NOT_SMF },
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x03, 0x00, 0x01, 0x00, 0x60], .BAD_HEADER },
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x02, 0x00, 0x60], .BAD_HEADER },
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x02, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x04, 0x00, 0xFF, 0x2F, 0x00], .TRUNCATED }, // one track of two
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x10, 0x00, 0xFF], .TRUNCATED }, // chunk longer than the file
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x03, 0x00, 0x3C, 0x40], .BAD_EVENT }, // no running status yet
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x02, 0x00, 0xF8], .BAD_EVENT }, // real time in a file
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x05, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F], .BAD_QUANTITY },
        .{ .[0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
             0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x03, 0x00, 0x90, 0x3C], .TRUNCATED }, // note cut off
    ];
    for CASES {
        smf, error := read_smf(it.bytes);
        free_smf(*smf);
        expect_equal(error.kind, it.kind, tprint("case %", it_index));
        expect(error_text(error) != "no error");
    }
    smf, error := load_smf("no/such/file.mid");
    expect_equal(error.kind, Smf_Error_Kind.FILE);
    free_smf(*smf);
    free_smf(*smf); // twice is fine
} @test

skips_unknown_chunks_and_events_after_the_end :: (t: *Test) {
    bytes := u8.[
        0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
        0x58, 0x46, 0x49, 0x48, 0x00, 0x00, 0x00, 0x02, 0x12, 0x34, // an unknown chunk
        0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x0A, 0x00, 0xFF, 0x2F, 0x00, 0x00, 0x90, 0x3C, 0x40, 0x00, 0x00,
    ];
    smf, error := read_smf(bytes);
    defer free_smf(*smf);
    require_equal(error.kind, Smf_Error_Kind.NONE);
    expect_equal(smf.tracks[0].events.count, 1);
} @test

merges_tracks_in_tick_order :: (t: *Test) {
    smf, error := load_smf(tprint("%fixtures/format1.mid", #filepath));
    defer free_smf(*smf);
    require_equal(error.kind, Smf_Error_Kind.NONE);
    merged := merge_tracks(smf);
    defer array_free(merged);
    expect_equal(merged.count, 25 - 3);
    for 1..merged.count - 1 expect(merged[it - 1].tick <= merged[it].tick);
    // At tick 960: the tempo change (track 0) comes before track 1's events.
    for merged if it.tick == 960 {
        expect_equal(it.track, 0);
        expect_equal(it.meta, Smf_Meta.TEMPO);
        break;
    }
    // At tick 2880 the Lead's events come before the Bass's Note Off.
    last := merged[merged.count - 1];
    expect_equal(last.track, 2);
    expect_equal(last.message, midi_note_off(3, 36, 64));
} @test
