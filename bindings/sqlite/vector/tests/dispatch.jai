// vec1 picks its code for the processor when it starts. If it fell back to scalar code on a processor with AVX2, results
// would still be right, only slower, so nothing else would notice: this does. The processor's features come from the
// standard library's own check, not vec1's.
SIMD :: #import "Extensions/SIMD";

vec1_uses_the_best_code_for_this_processor :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    info, err := vector_info(db);
    ok(err);
    print("    %\n", info);
    expect(begins_with(info, "version 0.8 ("), info);
    #if CPU == .X64 {
        if SIMD.cpu_features().avx2 expect(contains(info, "(AVX2,"), tprint("this processor has AVX2, and vec1 says %", info));
        else                        expect(contains(info, "(Scalar,"), tprint("this processor lacks AVX2, and vec1 says %", info));
    } else #if CPU == .ARM64 {
        expect(contains(info, "(NEON,"), info);
    }
    expect(contains(info, "multi-threaded"), info);
} @test
