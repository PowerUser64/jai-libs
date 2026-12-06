// opus inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "opus";

#scope_file
#import "File_Utilities";
HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libopus.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    // At compile time: encode 20 ms of silence and a tone, and decode them, all in `#run`.
    AT_COMPILE_TIME :: #run compile_time_round_trip();

    compile_time_round_trip :: () -> [3] int {
        e, error := open_opus_encoder(48000, 1, options = .{bitrate = 32000, vbr = false});
        assert(!error.kind, "%", error_text(error));
        defer close(*e);
        d := open_opus_decoder(48000, 1);
        defer close(*d);
        frame: [960] float32;
        packet := encode(*e, frame);
        defer array_free(packet);
        out: [960] float32;
        n := decode(*d, packet, out);
        return .[packet.count, n, lookahead(e)];
    }

    runs_at_compile_time :: (t: *Test) {
        // 32 kbit/s CBR for 20 ms is 80 bytes.
        expect_equal(AT_COMPILE_TIME[0], 80);
        expect_equal(AT_COMPILE_TIME[1], 960);
        expect_equal(AT_COMPILE_TIME[2], 312);
    } @test
}
