// sherpa-onnx inside `#run`, where a shared build sits next to the archive. tools/make_shared.jai makes one on Linux, and
// without one this file has no tests at all: `#run` has nothing to call, and link.jai won't let it find a system library.
#import "Basic";
#import "Extensions/Testing";
#import "sherpa-onnx";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libsherpa-onnx.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    VERSION_AT_COMPILE_TIME :: #run sherpa_version();

    WAV_BYTES_AT_COMPILE_TIME :: #run wav_bytes();

    wav_bytes :: () -> int {
        samples := float32.[0, 0.5, -0.5];
        bytes, error := write_wave_to_memory(samples, 16000,, temp);
        assert(error == "", error);
        return bytes.count;
    }

    runs_at_compile_time :: (t: *Test) {
        expect_equal(VERSION_AT_COMPILE_TIME, sherpa_version());
        expect_equal(WAV_BYTES_AT_COMPILE_TIME, 44 + 3 * 2);
    } @test
}
