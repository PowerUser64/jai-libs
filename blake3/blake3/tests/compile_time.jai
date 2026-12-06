// BLAKE3 inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "blake3";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libblake3.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    DIGEST_AT_COMPILE_TIME :: #run hash("hello");

    STREAMED_AT_COMPILE_TIME :: #run -> string {
        h: Hasher;
        update(*h, "hel");
        update(*h, "lo");
        return to_hex(finalize(*h));
    };

    hashes_at_compile_time :: (t: *Test) {
        expect(equal(DIGEST_AT_COMPILE_TIME, hash("hello")));
        expect_equal(STREAMED_AT_COMPILE_TIME, "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f");
    } @test
}
