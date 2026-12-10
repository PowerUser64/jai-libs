// Bit-for-bit agreement with upstream's own programs, built by tools/oracle.jai with upstream's autotools:
// - rnnoise_demo's output on each of tests/signals.jai's ORACLE_CASES, as recorded in tests/golden/<simd>.txt;
// - dump_weights_blob's weights_blob.bin, against rnnoise_default_model_blob, from tests/golden/weights_blob.txt.
// RNNoise's x64 AVX2, SSE4.1 and SSE2 paths and its NEON path round differently, and on x64 so do CPUs whose
// approximate reciprocal instruction differs (Intel and AMD), so each has its own golden file, named by
// golden_name(); a machine with no golden file here skips the first test, and says so. CI's oracle job builds
// upstream's demo on its own machine, sets RNNOISE_GOLDEN_DIR to the folder it wrote, and RNNOISE_REQUIRE_GOLDEN=1 so
// that the test can't skip.
//
// A mutation that shows the first test can fail: in module.jai's s16 denoise_frame, round the output instead of
// truncating it (`cast(s16) floor(clamped + 0.5)`) and every case's hash differs.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "rnnoise";

matches_upstream_rnnoise_demo :: (t: *Test) {
    path := tprint("%/%.txt", golden_dir(), golden_name());
    text, ok := read_entire_file(path,, temp);
    if !ok {
        if environment_variable("RNNOISE_REQUIRE_GOLDEN") == "1" {
            fail(t, tprint("no %", path));
            return;
        }
        skip(t, tprint("no golden output for this machine (%); make it with tools/oracle.jai", golden_name()));
    }
    log("comparing with %", path);
    checked := 0;
    for line: split(text, "\n",, temp) {
        if !line || line[0] == #char "#" continue;
        fields := split(line, " ",, temp);
        require(fields.count == 5, tprint("bad line in %: %", path, line));
        name := fields[0];
        input := oracle_input(name,, temp);
        expect_equal(tprint("0x%", hex(fnv1a64(as_bytes(input)))), fields[1], tprint("%: the input isn't what the oracle was given", name));

        // What rnnoise_demo does: whole frames only, and the first frame's output dropped.
        output: [..] s16;
        output.allocator = temp;
        d, error := open_rnnoise();
        defer close(*d);
        require_equal(error, "");
        out: [RNNOISE_FRAME_SIZE] s16;
        for k: 0..input.count / RNNOISE_FRAME_SIZE - 1 {
            denoise_frame(*d, out, array_view(input, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
            if k > 0 array_add(*output, ..out);
        }
        expect_equal(tprint("%", output.count), fields[2], tprint("%: output length", name));
        expect_equal(tprint("0x%", hex(fnv1a64(as_bytes(output)))), fields[3], tprint("%: output differs from rnnoise_demo's", name));
        checked += 1;
    }
    expect_equal(checked, ORACLE_CASES.count);
} @test

default_model_blob_matches_dump_weights_blob :: (t: *Test) {
    text, ok := read_entire_file(tprint("%/weights_blob.txt", golden_dir()),, temp);
    require(ok);
    blob := rnnoise_default_model_blob();
    defer array_free(blob);
    for line: split(text, "\n",, temp) {
        if !line || line[0] == #char "#" continue;
        fields := split(line, " ",, temp);
        require(fields.count == 3);
        expect_equal(tprint("%", blob.count), fields[0], "size");
        expect_equal(tprint("0x%", hex(fnv1a64(blob))), fields[1], "FNV-1a of the blob");
        return;
    }
    fail(t, "no line in tests/golden/weights_blob.txt");
} @test

#scope_file
golden_dir :: () -> string {
    dir := environment_variable("RNNOISE_GOLDEN_DIR");
    return ifx dir then dir else tprint("%golden", #filepath);
}

// "neon" on arm64; on x64 the code path and the CPU's RCPPS fingerprint, as tools/oracle.jai names its files.
golden_name :: () -> string {
    C :: #import "rnnoise/c";
    signature := C.rnnoise_jai_rcp_signature();
    if !signature return rnnoise_simd();
    return tprint("%-%", rnnoise_simd(), formatInt(signature, base = 16, minimum_digits = 8));
}

hex :: (x: u64) -> string {
    return tprint("%", formatInt(x, base = 16, minimum_digits = 16));
}
