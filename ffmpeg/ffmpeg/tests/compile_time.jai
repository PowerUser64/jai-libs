// FFmpeg inside `#run`, where a shared build sits next to the archive. It's opt-in: tools/make_shared.jai makes one, and
// without one this file holds no test.
#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libffmpeg.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    VERSION_AT_COMPILE_TIME :: #run ffmpeg_version();
    DECODERS_AT_COMPILE_TIME :: #run ffmpeg_decoder_names().count;
    FLIP_WIDTH_AT_COMPILE_TIME :: #run compile_time_scale();

    compile_time_scale :: () -> int {
        source := alloc_video_frame(16, 16, .GRAY8);
        defer close(*source);
        scaler := make_scaler(8, 4, .RGB24);
        defer close(*scaler);
        out, err := scale_frame(*scaler, source);
        assert(err.kind == .NONE, err.message);
        return out.width;
    }

    ffmpeg_runs_at_compile_time :: (t: *Test) {
        expect_equal(VERSION_AT_COMPILE_TIME, ffmpeg_version());
        expect(DECODERS_AT_COMPILE_TIME >= 50);
        expect_equal(FLIP_WIDTH_AT_COMPILE_TIME, 8);
    } @test
}
