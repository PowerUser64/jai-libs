// Upstream's own test vectors, from Chromaprint 1.6.2's tests/test_api.cpp, test_simhash.cpp and the compressor tests.
// The numbers here were all written by Chromaprint's authors.
#import "Basic";
#import "File";
#import "Extensions/Testing";
#import "chromaprint";
Raw :: #import "chromaprint/c";

silence_fingerprint :: (algorithm := Chromaprint_Algorithm.TEST2) -> Fingerprint {
    silence: [133120] s16; // upstream feeds 130 blocks of 1024
    fp, error := fingerprint(silence, 44100, 1, algorithm);
    expect_equal(error, "");
    return fp;
}

silence_gives_upstreams_fingerprint :: (t: *Test) {
    fp := silence_fingerprint();
    defer free_fingerprint(*fp);
    expect_equal(fp.encoded, "AQAAA0mUaEkSRZEGAA");
    expect_equal(fp.hash, 627964279);
    expect_equal(fp.raw.count, 3);
    for fp.raw expect_equal(it, 627964279);
    expect(fp.algorithm == .TEST2);
} @test

// The raw API, to check the same bytes reach the same answers: these use algorithm 55, which the enum refuses.
raw_api_encodes_upstreams_bytes :: (t: *Test) {
    items := u32.[1, 0];
    encoded: *u8;
    size: s32;
    expect_equal(Raw.chromaprint_encode_fingerprint(items.data, 2, 55, *encoded, *size, 0), 1);
    defer Raw.chromaprint_dealloc(encoded);
    expected := u8.[55, 0, 0, 2, 65, 0];
    expect_equal(size, 6);
    for expected expect_equal(encoded[it_index], it);

    text: *u8;
    expect_equal(Raw.chromaprint_encode_fingerprint(items.data, 2, 55, *text, *size, 1), 1);
    defer Raw.chromaprint_dealloc(text);
    expect_equal(to_string(text), "NwAAAkEA");
} @test

encodes_upstreams_bytes_under_a_known_algorithm :: (t: *Test) {
    // Upstream's vector for { 1, 0 }, with its first byte, the algorithm, being 1 in place of 55.
    binary, error := encode_fingerprint(.[1, 0], .TEST2, .BINARY);
    defer free(binary);
    expect_equal(error, "");
    expected := u8.[1, 0, 0, 2, 65, 0];
    expect_equal(binary.count, 6);
    for expected expect_equal(binary[it_index], it);

    text:, error = encode_fingerprint(.[1, 0]);
    defer free(text);
    expect_equal(error, "");
    expect_equal(text, "AQAAAkEA");
} @test

compressor_vectors :: (t: *Test) {
    // From test_fingerprint_compressor.cpp, after the leading algorithm byte: { 1 } and { 7 } and { 1 << 6 }.
    check :: (value: u32, expected: [] u8) {
        items := u32.[0];
        items[0] = value;
        binary, error := encode_fingerprint(items, .TEST1, .BINARY);
        defer free(binary);
        expect_equal(error, "");
        expect_equal(binary.count, expected.count);
        for expected expect_equal(binary[it_index], it);
    }
    check(1, u8.[0, 0, 0, 1, 1]);
    check(7, u8.[0, 0, 0, 1, 73, 0]);
    check(1 << 6, u8.[0, 0, 0, 1, 7, 0]);
} @test

UPSTREAM_ENCODED :: "AQAAEwkjrUmSJQpUHflR9mjSJMdZpcO_Imdw9dCO9Clu4_wQPvhCB01w6xAtXNcAp5RASgDBhDSCGGIAcwA";

decodes_upstreams_text :: (t: *Test) {
    raw, algorithm, error := decode_fingerprint(UPSTREAM_ENCODED);
    defer array_free(raw);
    expect_equal(error, "");
    expect(algorithm == .TEST2);
    expect_equal(raw.count, 19);
    // Upstream writes these as int: -587455133 and -591649759.
    expect_equal(cast,no_check(s32) raw[0], -587455133);
    expect_equal(cast,no_check(s32) raw[1], -591649759);

    items, header_algorithm, header_error := decode_fingerprint_header(UPSTREAM_ENCODED);
    expect_equal(header_error, "");
    expect_equal(items, 19);
    expect(header_algorithm == .TEST2);
} @test

decodes_upstreams_binary :: (t: *Test) {
    // {55, 0, 0, 2, 65, 0} with the algorithm changed, as above.
    data := u8.[4, 0, 0, 2, 65, 0];
    binary: string;
    binary.data = data.data;
    binary.count = data.count;

    raw, algorithm, error := decode_fingerprint(binary, .BINARY);
    defer array_free(raw);
    expect_equal(error, "");
    expect(algorithm == .TEST5);
    expect_equal(raw.count, 2);
    expect_equal(raw[0], 1);
    expect_equal(raw[1], 0);

    items, header_algorithm, header_error := decode_fingerprint_header(binary, .BINARY);
    expect_equal(header_error, "");
    expect_equal(items, 2);
    expect(header_algorithm == .TEST5);
} @test

decodes_upstreams_empty_fingerprint :: (t: *Test) {
    raw, algorithm, error := decode_fingerprint("AQAAAA");
    expect_equal(error, "");
    expect_equal(raw.count, 0);
    expect(algorithm == .TEST2);
} @test

refuses_what_upstream_refuses :: (t: *Test) {
    for string.["null", "coustid Fingerprint", ""] {
        raw, _, error := decode_fingerprint(it);
        expect(error != "", tprint("accepted %", it));
        expect_equal(raw.count, 0);
        _, _, header_error := decode_fingerprint_header(it);
        expect(header_error != "", tprint("accepted the header of %", it));
    }

    // Six distances of 6 reach bit 36: this one used to be undefined behavior, and 1.6.2 refuses it.
    data := u8.[0, 0, 0, 1, 182, 109, 3];
    past_32: string;
    past_32.data = data.data;
    past_32.count = data.count;
    raw, _, error := decode_fingerprint(past_32, .BINARY);
    expect(error != "");
    expect_equal(raw.count, 0);
} @test

refuses_an_unknown_algorithm_in_the_header :: (t: *Test) {
    data := u8.[55, 0, 0, 2, 65, 0];
    binary: string;
    binary.data = data.data;
    binary.count = data.count;
    _, _, error := decode_fingerprint(binary, .BINARY);
    expect_equal(error, "chromaprint.decode_fingerprint: unknown algorithm 55");
    _, _, header_error := decode_fingerprint_header(binary, .BINARY);
    expect_equal(header_error, "chromaprint.decode_fingerprint_header: unknown algorithm 55");
} @test

hash_vectors :: (t: *Test) {
    expect_equal(hash_fingerprint(.[19681, 22345, 312312, 453425]), 17249);
    expect_equal(hash_fingerprint(.[]), 0);
} @test

// The real recordings in upstream's tests/data are never committed. They're here only when a maintainer's build has
// unpacked upstream's source, so a test needing one is reported as skipped when it isn't.
upstream_data :: () -> string {
    return tprint("%../.build/chromaprint-1.6.2/tests/data/", #filepath);
}

read_raw_pcm :: (name: string) -> [] s16, found: bool {
    data, ok := read_entire_file(tprint("%1%2", upstream_data(), name), log_errors = false);
    if !ok return .[], false;
    samples: [] s16;
    samples.data = cast(*s16) data.data;
    samples.count = data.count / 2;
    return samples, true;
}

upstreams_recording_gives_upstreams_fingerprint :: (t: *Test) {
    samples, found := read_raw_pcm("test_stereo_44100.raw");
    if !found skip(t, "upstream's tests/data/test_stereo_44100.raw isn't here; run tools/build_libs.jai -- force to unpack upstream's source");
    defer free(samples.data);
    // Yes, upstream calls this stereo file mono in this test, and the expected value depends on it.
    fp, error := fingerprint(samples, 44100, 1);
    defer free_fingerprint(*fp);
    expect_equal(error, "");
    expect_equal(fp.encoded, "AQAAC0kkZUqYREkUnFAXHk8uuMZl6EfO4zu-4ABKFGESWIIMEQE");
    expect_equal(fp.hash, 3732003127);
} @test
