// SoLoud inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "testkit";
#import "soloud";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libsoloud.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    AT_COMPILE_TIME :: #run compile_time_frames();

    // Speech, with the null driver, on the compiler's thread. It returns how many frames it took, or 0 if it was silent.
    compile_time_frames :: () -> int {
        engine: Soloud;
        error := init(*engine, .NULL_DRIVER);
        assert(error.kind == .NONE, error.message);
        defer close(*engine);

        speech, speech_error := make_soloud_speech("Compiled.");
        assert(speech_error.kind == .NONE, speech_error.message);
        defer close(*speech);
        play(engine, speech);
        samples := render_until_finished(engine, 10);
        defer array_free(samples);

        loudest: float32;
        for samples loudest = max_or_nan(loudest, abs(it));
        if loudest >= 0.01 return samples.count / 2;     // a NaN isn't, and isn't less than 0.01 either
        return 0;
    }

    renders_at_compile_time :: (t: *Test) {
        expect(AT_COMPILE_TIME > 2048);

        // The same speech at run time, through the static archive.
        expect_equal(AT_COMPILE_TIME, compile_time_frames());
    } @test
}
