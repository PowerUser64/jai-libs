// Chromaprint inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "chromaprint";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libchromaprint.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    AT_COMPILE_TIME :: #run compile_time_fingerprint();

    compile_time_fingerprint :: () -> string {
        silence: [133120] s16;
        fp, error := fingerprint(silence, 44100, 1);
        assert(error == "");
        return fp.encoded;
    }

    fingerprints_at_compile_time :: (t: *Test) {
        expect_equal(AT_COMPILE_TIME, "AQAAA0mUaEkSRZEGAA");
    } @test
}
