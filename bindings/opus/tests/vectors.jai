// The official test vectors of RFC 6716 as updated by RFC 8251: twelve bitstreams with reference decodings. Each is
// decoded here, mono and stereo, as upstream's tests/run_vectors.sh does with opus_demo, and must
//   - reach the final range coder state recorded for every packet, which checks the entropy decoding bit for bit, and
//   - pass upstream's quality metric, opus_compare (ported in opus_compare.jai), against the reference decoding.
//
// The vectors are a 75 MB download, so they aren't committed; this says it's skipped without them. To run it:
//   jaic tools/fetch_testvectors.jai -interp
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Extensions/Testing";
#import "opus";

#scope_file
C :: #import "opus/c";
VECTORS :: "../.build/opus_newvectors";
vector_folder :: () -> string { return tprint("%%", #filepath, VECTORS); }
#scope_export

Bitstream_Packet :: struct {
    data: [] u8;      // empty for a lost packet
    final_range: u32; // the encoder's final range, as opus_demo recorded it
}

// opus_demo's format: for each packet, a 32-bit big-endian length, the encoder's final range, likewise, then the bytes.
read_bitstream :: (bytes: [] u8) -> [..] Bitstream_Packet, ok: bool {
    packets: [..] Bitstream_Packet;
    at := 0;
    be32 :: (b: [] u8, at: int) -> u32 { return ((cast(u32) b[at]) << 24) | ((cast(u32) b[at + 1]) << 16) | ((cast(u32) b[at + 2]) << 8) | (cast(u32) b[at + 3]); }
    while at + 8 <= bytes.count {
        size := cast(int) be32(bytes, at);
        range := be32(bytes, at + 4);
        at += 8;
        if size > 1500 * 4 || at + size > bytes.count return packets, false;
        array_add(*packets, .{array_view(bytes, at, size), range});
        at += size;
    }
    return packets, at == bytes.count;
}

// Decodes as opus_demo -d does: a lost packet is concealed at the last packet's length, or rebuilt from the next
// packet's FEC data when that has some. Returns the samples and how many packets' final ranges differed.
decode_bitstream :: (packets: [] Bitstream_Packet, rate: int, channels: int) -> [..] s16, range_mismatches: int, decode_errors: int {
    d, error := open_opus_decoder(rate, channels);
    defer close(*d);
    assert(!error.kind);
    C.opus_shim_decoder_set(d.handle, C.OPUS_SET_IGNORE_EXTENSIONS_REQUEST, 1); // as run_vectors.sh's -ignore_extensions
    out: [..] s16;
    buffer := NewArray(rate / 1000 * 120 * channels, s16,, temp);
    mismatches, errors, lost := 0, 0, 0;
    for packets {
        if !it.data.count { lost += 1; continue; }
        for fr: 0..lost - 1 {
            duration := last_packet_duration(d);
            view := array_view(buffer, 0, duration * channels);
            n: int;
            failure: Opus_Error;
            if fr == lost - 1 && packet_info(it.data).has_fec n, failure = decode_fec(*d, it.data, view);
            else                                             n, failure = conceal(*d, view);
            if failure.kind errors += 1;
            else array_add(*out, ..array_view(buffer, 0, n * channels));
        }
        lost = 0;
        n, failure := decode(*d, it.data, buffer);
        if failure.kind { errors += 1; continue; }
        array_add(*out, ..array_view(buffer, 0, n * channels));
        if final_range(d) != it.final_range mismatches += 1;
    }
    return out, mismatches, errors;
}

read_s16 :: (path: string) -> [] s16 {
    text, ok := read_entire_file(path);
    assert(ok, "can't read %", path);
    return .{count = text.count / 2, data = cast(*s16) text.data};
}

rfc8251_test_vectors :: (t: *Test) {
    folder := copy_string(vector_folder());
    defer free(folder);
    if !file_exists(tprint("%/testvector01.bit", folder)) {
        skip(t, "the test vectors aren't here; get them with: jaic tools/fetch_testvectors.jai -interp");
        return;
    }
    mono_total, stereo_total: float64;
    for n: 1..12 {
        name := tprint("testvector%", formatInt(n, minimum_digits = 2));
        bytes, ok := read_entire_file(tprint("%/%.bit", folder, name));
        require(ok);
        defer free(bytes);
        packets, complete := read_bitstream(cast([] u8) bytes);
        defer array_free(packets);
        expect(complete, tprint("%.bit doesn't parse", name));
        reference := read_s16(tprint("%/%.dec", folder, name));
        defer free(reference.data);
        reference_m := read_s16(tprint("%/%m.dec", folder, name));
        defer free(reference_m.data);
        for channels: 1..2 {
            decoded, mismatches, errors := decode_bitstream(packets, 48000, channels);
            defer array_free(decoded);
            expect_equal(errors, 0, tprint("% decoding % channels", name, channels));
            expect_equal(mismatches, 0, tprint("%: % of % packets ended in another range coder state", name, mismatches, packets.count));
            // Either reference may match, as in run_vectors.sh: RFC 8251 changed the decoder slightly.
            result := opus_compare(reference, decoded, channels);
            if result.failure || result.quality < 0 {
                second := opus_compare(reference_m, decoded, channels);
                if !second.failure && second.quality > result.quality result = second;
            }
            expect(!result.failure, tprint("%: %", name, result.failure));
            if !assert_that(result.quality, at_least(0)) print("% with % channels FAILS: weighted error %\n", name, channels, result.error);
            log(t, "% % channels: % packets, quality %", name, channels, packets.count, result.quality);
            if channels == 1 mono_total += result.quality; else stereo_total += result.quality;
        }
    }
    log(t, "average quality: mono %, stereo %", mono_total / 12, stereo_total / 12);
} @test @slow @timeout(900)

// opus_compare itself: identical signals score 100, and noise of a known level scores lower the louder it is.
opus_compare_scores_known_differences :: (t: *Test) {
    N :: 48000;
    reference := NewArray(N * 2, s16);
    defer array_free(reference);
    state: u32 = 1;
    for * reference {
        state = state * 1664525 + 1013904223;
        it.* = cast(s16) (8000 * sin(TAU64 * 440 * (it_index / 2) / 48000.0) + cast(s32) (state >> 24) - 128);
    }
    same := opus_compare(reference, reference, 2);
    expect_near(same.quality, 100, 0.001);
    noisy := array_copy(reference);
    defer array_free(noisy);
    last := 100.0;
    for level: int.[30, 300, 3000] {
        for * noisy {
            state = state * 1664525 + 1013904223;
            it.* = cast(s16) (reference[it_index] + cast(s32) ((state >> 16) % cast(u32) (2 * level + 1)) - level);
        }
        q := opus_compare(reference, noisy, 2).quality;
        if !assert_that(q, less_than(last)) print("noise at % scored %, not below %\n", level, q, last);
        last = q;
    }
    if !assert_that(last, less_than(0)) print("loud noise still passes, at %\n", last);
    short := opus_compare(reference, array_view(reference, 0, 1000), 2);
    expect(short.failure != "");
} @test
