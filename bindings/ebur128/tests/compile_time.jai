// libebur128 inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libebur128.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    AT_COMPILE_TIME :: #run compile_time_loudness();

    compile_time_loudness :: () -> float64 {
        samples := tone(.[.{ 5, -23 }]);
        defer array_free(samples);
        summary, error := measure_loudness(samples, 2, RATE);
        assert(error.kind == .NONE);
        return summary.integrated;
    }

    measures_at_compile_time :: (t: *Test) {
        expect_near(AT_COMPILE_TIME, -23, 0.1);
        // The same audio at run time gives the same answer, from the archive.
        expect_equal(AT_COMPILE_TIME, compile_time_loudness());
    } @test
} else {
    measures_at_compile_time :: (t: *Test) {
        skip(t, "no lib/linux-x64/libebur128.so, or not on linux-x64");
    } @test
}
