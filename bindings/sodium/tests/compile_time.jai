// libsodium inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#scope_file
#import "Basic";
#import "File_Utilities";
#import "Extensions/Testing";
#import "sodium";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libsodium.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    // A digest computed while compiling, and the RFC 7693 vector computed the same way.
    AT_COMPILE_TIME :: #run blake2b("compile-time input");
    ABC_AT_COMPILE_TIME :: #run compile_time_abc();

    compile_time_abc :: () -> string {
        digest: [64] u8;
        assert(blake2b_into(digest, "abc"));
        return encode_hex(digest);
    }

    hashes_at_compile_time :: (t: *Test) {
        push_allocator(temp);
        expect_equal(ABC_AT_COMPILE_TIME, "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
        // The same input at run time gives the same answer, from the archive.
        at_run_time := blake2b("compile-time input");
        expect(constant_time_equal(AT_COMPILE_TIME, at_run_time));
    } @test
} else {
    hashes_at_compile_time :: (t: *Test) {
        skip(t, "no lib/linux-x64/libsodium.so, or not on linux-x64");
    } @test
}
