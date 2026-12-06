// zstd inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "zstd";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libzstd.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    // An asset compressed while compiling, as a program might embed one.
    ASSET :: #run log_lines(500);
    PACKED :: #run compile_time_compress(ASSET);

    compile_time_compress :: (text: string) -> string {
        packed, error := compress(text, .{ level = 19, checksum = true });
        assert(error.kind == .NONE, error_text(error));
        return cast(string) packed;
    }

    compresses_at_compile_time :: (t: *Test) {
        packed := cast([] u8) PACKED;
        expect(packed.count > 0 && packed.count < ASSET.count / 3, tprint("% bytes from %", packed.count, ASSET.count));
        header := frame_header(packed);
        expect_equal(header.content_size, ASSET.count);
        expect(header.has_checksum);
        back, error := decompress(packed);
        defer array_free(back);
        expect_equal(error.kind, Zstd_Error_Kind.NONE);
        expect(cast(string) back == ASSET);
        // The same as at run time: one library, one version.
        again := compress(ASSET, .{ level = 19, checksum = true });
        defer array_free(again);
        expect_equal(again, packed);
    } @test
} else {
    compresses_at_compile_time :: (t: *Test) {
        skip(t, "compile-time zstd needs lib/linux-x64/libzstd.so, which only linux-x64 has");
    } @test
}
