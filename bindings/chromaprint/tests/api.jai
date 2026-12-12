// The wrapper's own promises: errors, cleanup, memory, conversions and the similarity helper.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "chromaprint";
C :: #import "chromaprint/c";

version_matches_the_header :: (t: *Test) {
    expect_equal(chromaprint_version(), tprint("%.%.%", C.CHROMAPRINT_VERSION_MAJOR, C.CHROMAPRINT_VERSION_MINOR, C.CHROMAPRINT_VERSION_PATCH));
    expect_equal(chromaprint_version(), "1.6.2");
} @test

enum_matches_the_header :: (t: *Test) {
    expect_equal(cast(s32) Chromaprint_Algorithm.TEST1, cast(s32) C.ChromaprintAlgorithm.TEST1);
    expect_equal(cast(s32) Chromaprint_Algorithm.TEST2, cast(s32) C.ChromaprintAlgorithm.DEFAULT);
    expect_equal(cast(s32) Chromaprint_Algorithm.TEST5, cast(s32) C.ChromaprintAlgorithm.TEST5);
} @test

raw_api_takes_the_wrappers_handle :: (t: *Test) {
    f := open_fingerprinter(.TEST3);
    defer close(*f);
    expect_equal(C.chromaprint_get_algorithm(f.handle), 2);
} @test

too_little_audio_is_an_error :: (t: *Test) {
    song := make_song(1, 6);
    defer array_free(song);

    expect_too_short :: (samples: [] s16) {
        fp, error := fingerprint(samples, SAMPLE_RATE, 1);
        expect(begins_with(error, "chromaprint.finish: too little audio"), tprint("gave \"%\" for % samples", error, samples.count));
        expect_equal(fp.raw.count, 0);
        expect_equal(fp.encoded, "");
        free_fingerprint(*fp);
    }
    expect_too_short(.[]);
    expect_too_short(array_view(song, 0, 1));
    expect_too_short(array_view(song, 0, SAMPLE_RATE / 10));
    expect_too_short(array_view(song, 0, SAMPLE_RATE));
    expect_too_short(array_view(song, 0, SAMPLE_RATE * 2));

    // 2.6 seconds and a bit more is what `delay_ms` says it takes.
    _, message := fingerprint(array_view(song, 0, SAMPLE_RATE), SAMPLE_RATE, 1);
    expect_equal(message, "chromaprint.finish: too little audio for a fingerprint: 1000 ms, and TEST2 needs more than 2600 ms");
    just_enough, just_enough_error := fingerprint(array_view(song, 0, SAMPLE_RATE * 28 / 10), SAMPLE_RATE, 1);
    defer free_fingerprint(*just_enough);
    expect_equal(just_enough_error, "");
    expect_equal(just_enough.raw.count, 1);

    enough, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*enough);
    expect_equal(error, "");
    expect(enough.raw.count > 0);
} @test

all_silence_under_test4_is_an_error :: (t: *Test) {
    silence: [SAMPLE_RATE * 8] s16;
    fp, error := fingerprint(silence, SAMPLE_RATE, 1, .TEST4);
    defer free_fingerprint(*fp);
    expect(begins_with(error, "chromaprint.finish: too little audio"), error);
} @test

bad_arguments_are_errors :: (t: *Test) {
    samples: [16] s16;
    expect_failure :: (sample_rate: int, channels: int, wanted: string, samples: [] s16) {
        fp, error := fingerprint(samples, sample_rate, channels);
        expect_equal(error, wanted);
        expect_equal(fp.raw.count, 0);
    }
    expect_failure(0, 1, "chromaprint.start: sample rate must be above 1000 and at most 1000000, not 0", samples);
    expect_failure(1000, 1, "chromaprint.start: sample rate must be above 1000 and at most 1000000, not 1000", samples);
    expect_failure(-44100, 1, "chromaprint.start: sample rate must be above 1000 and at most 1000000, not -44100", samples);
    expect_failure(1 << 40, 1, tprint("chromaprint.start: sample rate must be above 1000 and at most 1000000, not %", 1 << 40), samples);
    expect_failure(44100, 0, "chromaprint.start: channels must be at least 1, not 0", samples);
    expect_failure(44100, -2, "chromaprint.start: channels must be at least 1, not -2", samples);
    expect_failure(44100, 3, "chromaprint.fingerprint: 16 samples don't divide into 3 channels", samples);

    unknown := cast(Chromaprint_Algorithm) 77;
    _, error := fingerprint(samples, 44100, 1, unknown);
    expect_equal(error, "chromaprint.open_fingerprinter: unknown algorithm 77");
    _, encode_error := encode_fingerprint(.[1], unknown);
    expect_equal(encode_error, "chromaprint.encode_fingerprint: unknown algorithm 77");
} @test

a_zero_fingerprinter_fails_clearly :: (t: *Test) {
    f: Fingerprinter;
    samples: [4] s16;
    NOT_OPEN :: "this Fingerprinter isn't open; get one from open_fingerprinter";
    expect_equal(start(*f, 44100, 1), tprint("chromaprint.start: %", NOT_OPEN));
    expect_equal(feed(*f, samples), tprint("chromaprint.feed: %", NOT_OPEN));
    fp, error := finish(*f);
    expect_equal(error, tprint("chromaprint.finish: %", NOT_OPEN));
    expect_equal(fp.raw.count, 0);
    _, take_error := take_fingerprint(*f);
    expect_equal(take_error, tprint("chromaprint.take_fingerprint: %", NOT_OPEN));
    expect_equal(set_silence_threshold(*f, 10), tprint("chromaprint.set_silence_threshold: %", NOT_OPEN));
    expect_equal(duration(f), 0);
} @test

close_is_safe_twice_and_zeroes :: (t: *Test) {
    f := open_fingerprinter();
    expect(f.handle != null);
    close(*f);
    expect(f.handle == null);
    close(*f);

    zero: Fingerprinter;
    close(*zero);

    // And a closed one is a zero one.
    expect(begins_with(feed(*f, .[]), "chromaprint.feed: this Fingerprinter isn't open"));

    bad, error := open_fingerprinter(cast(Chromaprint_Algorithm) -1);
    expect(error != "");
    close(*bad);
} @test

out_of_order_calls_fail_clearly :: (t: *Test) {
    f := open_fingerprinter();
    defer close(*f);
    samples: [4] s16;

    // Chromaprint itself would divide by zero on a feed before a start.
    expect_equal(feed(*f, samples), "chromaprint.feed: nothing is in progress; call start first");
    fp, error := finish(*f);
    expect_equal(error, "chromaprint.finish: nothing is in progress; call start first");
    expect_equal(fp.raw.count, 0);
    _, take_error := take_fingerprint(*f);
    expect_equal(take_error, "chromaprint.take_fingerprint: nothing is in progress; call start first");

    song := make_song(1, 5);
    defer array_free(song);
    expect_equal(start(*f, SAMPLE_RATE, 1), "");
    expect_equal(feed(*f, song), "");
    done, done_error := finish(*f);
    defer free_fingerprint(*done);
    expect_equal(done_error, "");
    expect_equal(feed(*f, samples), "chromaprint.feed: nothing is in progress; call start first");
    _, second_error := finish(*f);
    expect_equal(second_error, "chromaprint.finish: nothing is in progress; call start first");
} @test

audio_ending_mid_frame_is_an_error :: (t: *Test) {
    f := open_fingerprinter();
    defer close(*f);
    expect_equal(start(*f, SAMPLE_RATE, 2), "");
    samples: [5] s16;
    expect_equal(feed(*f, samples), "");
    _, error := finish(*f);
    expect_equal(error, "chromaprint.finish: 5 samples don't divide into 2 channels");
} @test

silence_threshold_only_applies_to_test4 :: (t: *Test) {
    plain := open_fingerprinter(.TEST2);
    defer close(*plain);
    expect_equal(set_silence_threshold(*plain, 100), "chromaprint.set_silence_threshold: TEST2 doesn't remove silence");

    f := open_fingerprinter(.TEST4);
    defer close(*f);
    expect(begins_with(set_silence_threshold(*f, -1), "chromaprint.set_silence_threshold: threshold must be"));
    expect(begins_with(set_silence_threshold(*f, 32768), "chromaprint.set_silence_threshold: threshold must be"));
    expect_equal(set_silence_threshold(*f, 100), "");

    // A threshold above everything in the song leaves nothing, and start must not forget it.
    song := make_song(1, 5);
    defer array_free(song);
    expect_equal(set_silence_threshold(*f, 32767), "");
    for 1..2 {
        expect_equal(start(*f, SAMPLE_RATE, 1), "");
        expect_equal(feed(*f, song), "");
        fp, error := finish(*f);
        defer free_fingerprint(*fp);
        expect(begins_with(error, "chromaprint.finish: too little audio"), error);
    }
} @test

encoding_round_trips :: (t: *Test) {
    song := make_song(12, 10);
    defer array_free(song);
    for algorithm: ALGORITHMS {
        fp, error := fingerprint(song, SAMPLE_RATE, 1, algorithm);
        defer free_fingerprint(*fp);
        expect_equal(error, "");

        // The two routes to the encoded form, and to the hash, agree.
        encoded, encode_error := encode_fingerprint(fp.raw, algorithm);
        defer free(encoded);
        expect_equal(encode_error, "");
        expect_equal(encoded, fp.encoded);
        expect_equal(hash_fingerprint(fp.raw), fp.hash);

        for encoding: Fingerprint_Encoding.[.BASE64, .BINARY] {
            text, text_error := encode_fingerprint(fp.raw, algorithm, encoding);
            defer free(text);
            expect_equal(text_error, "");

            raw, decoded_algorithm, decode_error := decode_fingerprint(text, encoding);
            defer array_free(raw);
            expect_equal(decode_error, "");
            expect(decoded_algorithm == algorithm);
            expect_same_items(raw, fp.raw);

            items, header_algorithm, header_error := decode_fingerprint_header(text, encoding);
            expect_equal(header_error, "");
            expect_equal(items, fp.raw.count);
            expect(header_algorithm == algorithm);
        }
    }

    // Values with every bit pattern the format has to carry.
    edges := u32.[0, 1, 0xFFFF_FFFF, 0x8000_0000, 0, 0, 0xAAAA_AAAA, 0x5555_5555];
    text, error := encode_fingerprint(edges);
    defer free(text);
    expect_equal(error, "");
    raw, _, decode_error := decode_fingerprint(text);
    defer array_free(raw);
    expect_equal(decode_error, "");
    expect_same_items(raw, edges);

    // Nothing round trips too, as upstream's "AQAAAA".
    nothing, nothing_error := encode_fingerprint(.[]);
    defer free(nothing);
    expect_equal(nothing_error, "");
    expect_equal(nothing, "AQAAAA");
} @test

encoding_refuses_more_than_the_format_can_state :: (t: *Test) {
    too_many: [] u32; // Never read: refused on its size.
    too_many.count = 0x100_0000;
    encoded, error := encode_fingerprint(too_many);
    expect_equal(encoded, "");
    expect(begins_with(error, "chromaprint.encode_fingerprint: 16777216 items"), error);
} @test

truncated_data_fails_or_stays_in_bounds :: (t: *Test) {
    song := make_song(13, 6);
    defer array_free(song);
    fp, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*fp);
    expect_equal(error, "");
    for cut: 1..fp.encoded.count - 1 {
        piece := fp.encoded;
        piece.count = cut;
        raw, _, decode_error := decode_fingerprint(piece);
        defer array_free(raw);
        expect(decode_error != "" || raw.count == 0 || raw.count == fp.raw.count, tprint("cut at %: % items", cut, raw.count));
    }
} @test

similarity_does_the_arithmetic :: (t: *Test) {
    expect_equal(bit_error_rate(.[0], .[0]), 0.0);
    expect_equal(bit_error_rate(.[0], .[0xFFFF_FFFF]), 1.0);
    expect_equal(bit_error_rate(.[0xFFFF_0000], .[0x0000_0000]), 0.5);
    expect_equal(bit_error_rate(.[0, 0], .[0, 0xFF]), 0.125);
    expect_equal(bit_error_rate(.[0, 0, 7], .[0, 0]), 0.0); // over the part they share
    expect_equal(bit_error_rate(.[], .[1]), 1.0);

    expect_equal(similarity(.[], .[]), 0.0);
    expect_equal(similarity(.[1], .[]), 0.0);
    expect_equal(similarity(.[0xFFFF_FFFF], .[0]), 0.0);
    expect_equal(similarity(.[0xFFFF_0000], .[0]), 0.5);

    a := u32.[10, 20, 30, 40, 50, 60];
    shifted_later := u32.[30, 40, 50, 60];
    score, offset := similarity(a, shifted_later);
    expect_equal(score, 1.0);
    expect_equal(offset, 2);
    score, offset = similarity(shifted_later, a);
    expect_equal(score, 1.0);
    expect_equal(offset, -2);

    // Out of reach of the search.
    far := similarity(a, shifted_later, max_offset = 1);
    assert_that(far, less_than(1.0));

    // A tie goes to the smallest shift: all alignments of a constant are perfect.
    constant := u32.[5, 5, 5, 5];
    _, tied := similarity(constant, constant);
    expect_equal(tied, 0);

    // Too little overlap doesn't count, even if it's perfect: half of the shorter one is needed.
    one_end := u32.[1, 2, 3, 4, 5, 6, 7, 8];
    other_end := u32.[8, 100, 200, 300, 400, 500, 600, 700];
    _, ignored := similarity(one_end, other_end);
    expect(ignored != 7);
} @test

results_come_from_the_callers_allocator :: (t: *Test) {
    Counts :: struct {
        allocations: int;
        frees: int;
        bytes: int;
    }
    counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old: *void, data: *void) -> *void {
        counts := cast(*Counts) data;
        if mode == .ALLOCATE {
            counts.allocations += 1;
            counts.bytes += size;
        }
        if mode == .FREE counts.frees += 1;
        return context.default_allocator.proc(mode, size, old_size, old, context.default_allocator.data);
    }
    counts: Counts;
    a := Allocator.{ counting, *counts };

    song := make_song(14, 6);
    defer array_free(song);

    fp, error := fingerprint(song, SAMPLE_RATE, 1,, a);
    expect_equal(error, "");
    expect_equal(counts.allocations, 2);
    expect(counts.bytes >= fp.encoded.count + fp.raw.count * size_of(u32));

    // Freed under another allocator, it goes back to the one it came from.
    free_fingerprint(*fp);
    expect_equal(counts.frees, 2);
    expect_equal(fp.raw.count, 0);
    expect_equal(fp.encoded, "");
    free_fingerprint(*fp);
    expect_equal(counts.frees, 2);

    counts = .{};
    encoded := encode_fingerprint(.[1, 2, 3],, a);
    expect_equal(counts.allocations, 1);
    raw := decode_fingerprint(encoded,, a);
    expect_equal(counts.allocations, 2);
    push_allocator(a);
    free(encoded);
    array_free(raw);
    expect_equal(counts.frees, 2);
} @test

temporary_storage_works :: (t: *Test) {
    song := make_song(15, 6);
    defer array_free(song);
    fp, error := fingerprint(song, SAMPLE_RATE, 1,, temp);
    expect_equal(error, "");
    expect(fp.raw.count > 0);
    encoded := encode_fingerprint(fp.raw,, temp);
    expect_equal(encoded, fp.encoded);
    free_fingerprint(*fp); // A no-op on temporary storage, and still safe.
} @test

// The test framework sees what goes through context.allocator. This is for C's: malloc's own count of what's in use
// must not grow, however many results are made and released. Linux only, which is enough: the C calls are the same.
#if OS == .LINUX {
    Mallinfo :: struct {
        arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost: s32;
    }
    mallinfo :: () -> Mallinfo #c_call #foreign libc;
    libc :: #system_library "libc";

    c_memory_doesnt_leak :: (t: *Test) {
        song := make_song(16, 5);
        defer array_free(song);

        round :: (song: [] s16) {
            fp, error := fingerprint(song, SAMPLE_RATE, 1);
            defer free_fingerprint(*fp);
            expect_equal(error, "");

            encoded := encode_fingerprint(fp.raw);
            defer free(encoded);
            raw := decode_fingerprint(encoded);
            defer array_free(raw);

            // Each failure path has to release too.
            _, too_short := fingerprint(.[0, 0, 0], SAMPLE_RATE, 1);
            expect(too_short != "");
            _, _, bad := decode_fingerprint("null");
            expect(bad != "");

            f := open_fingerprinter();
            defer close(*f);
            expect_equal(start(*f, SAMPLE_RATE, 1), "");
            expect_equal(start(*f, SAMPLE_RATE, 1), "");
            expect_equal(feed(*f, song), "");
            part := take_fingerprint(*f);
            defer free_fingerprint(*part);
        }

        for 1..3 round(song);
        reset_temporary_storage();
        before := mallinfo().uordblks;
        for 1..30 {
            round(song);
            reset_temporary_storage();
        }
        growth := mallinfo().uordblks - before;
        print("malloc grew by % bytes over 30 rounds\n", growth);
        expect(growth < 4096, tprint("% bytes leaked in 30 rounds", growth));
    } @test
}
