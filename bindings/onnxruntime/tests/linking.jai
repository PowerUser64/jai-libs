// What linking the archive leaves in a program, checked on the test program itself.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "onnxruntime";

// The program's stack isn't executable: PT_GNU_STACK has no PF_X. Some of ONNX Runtime's assembly objects carry no stack
// note, and the build has to make up for it.
stack_is_not_executable :: (t: *Test) {
    #if OS != .LINUX {
        skip(t, "an ELF stack note exists on Linux only");
    } else {
        bytes, ok := read_entire_file("/proc/self/exe",, temp);
        require(ok, "can't read /proc/self/exe");
        b := cast([] u8) bytes;
        require(b.count > 64 && b[0] == 0x7f && b[1] == #char "E" && b[4] == 2);
        u16_at :: (b: [] u8, at: int) -> int {
            return cast(int) (cast(*u16) (b.data + at)).*;
        }
        u32_at :: (b: [] u8, at: int) -> int {
            return cast(int) (cast(*u32) (b.data + at)).*;
        }
        table := cast(int) (cast(*u64) (b.data + 32)).*;
        size := u16_at(b, 54);
        count := u16_at(b, 56);
        PT_GNU_STACK :: 0x6474e551;
        PF_X :: 1;
        found := false;
        for i: 0..count - 1 {
            at := table + i * size;
            if u32_at(b, at) != PT_GNU_STACK continue;
            found = true;
            expect(!(u32_at(b, at + 4) & PF_X), "the program's stack is executable");
        }
        expect(found, "no PT_GNU_STACK header, which means an executable stack");
    }
} @test

// Neither a shared ONNX Runtime nor libstdc++ is loaded: both are inside the archive, and private. (libgcc_s may be:
// the test runner's own backtraces load it. What the program links is checked below.)
no_shared_onnxruntime_or_cpp_runtime :: (t: *Test) {
    #if OS != .LINUX {
        skip(t, "/proc/self/maps exists on Linux only");
    } else {
        // ONNX Runtime has to have started, so anything it loads is loaded.
        version := onnxruntime_version();
        _, error := available_providers(,, temp);
        require(error.kind == .NONE, error_text(error));
        // /proc files say they're empty, so this reads until the end rather than by size.
        file, ok := file_open("/proc/self/maps");
        require(ok, "can't open /proc/self/maps");
        defer file_close(*file);
        text: String_Builder;
        text.allocator = temp;
        while true {
            chunk: [4096] u8 = ---;
            read_ok, n := file_read(file, chunk.data, chunk.count);
            if !read_ok || n <= 0 break;
            append(*text, chunk.data, n);
        }
        maps := builder_to_string(*text,, temp);
        expect(!contains(maps, "libonnxruntime"), "a shared libonnxruntime is loaded");
        expect(!contains(maps, "libstdc++"), "libstdc++ is loaded");
        expect(contains(maps, "libc.so") || contains(maps, "libc-"), "libc isn't listed, so this check can't see anything");
        expect_equal(version, "1.28.2");
    }
} @test

// The program asks the dynamic linker for no C++ runtime and no ONNX Runtime: its DT_NEEDED entries name only system C
// libraries.
needs_no_cpp_runtime :: (t: *Test) {
    #if OS != .LINUX {
        skip(t, "ELF DT_NEEDED exists on Linux only");
    } else {
        bytes, ok := read_entire_file("/proc/self/exe",, temp);
        require(ok, "can't read /proc/self/exe");
        b := cast([] u8) bytes;
        u16_at :: (b: [] u8, at: int) -> int {
            return cast(int) (cast(*u16) (b.data + at)).*;
        }
        u32_at :: (b: [] u8, at: int) -> int {
            return cast(int) (cast(*u32) (b.data + at)).*;
        }
        u64_at :: (b: [] u8, at: int) -> int {
            return cast(int) (cast(*u64) (b.data + at)).*;
        }
        SHT_DYNAMIC :: 6;
        DT_NEEDED :: 1;
        table := u64_at(b, 40);
        size := u16_at(b, 58);
        count := u16_at(b, 60);
        needed: [..] string;
        needed.allocator = temp;
        for i: 0..count - 1 {
            at := table + i * size;
            if u32_at(b, at + 4) != SHT_DYNAMIC continue;
            strings := table + u32_at(b, at + 40) * size; // sh_link: the string table
            strings_offset := u64_at(b, strings + 24);
            offset := u64_at(b, at + 24);
            entries := u64_at(b, at + 32) / 16;
            for e: 0..entries - 1 {
                tag := u64_at(b, offset + e * 16);
                if tag == 0 break;
                if tag == DT_NEEDED array_add(*needed, to_string(b.data + strings_offset + u64_at(b, offset + e * 16 + 8)));
            }
        }
        log(t, "DT_NEEDED: %", needed);
        expect(needed.count > 0, "no DT_NEEDED entries found, so this check can't see anything");
        for needed {
            expect(!contains(it, "stdc++") && !contains(it, "libgcc_s") && !contains(it, "c++") && !contains(it, "onnxruntime"), tprint("the program needs %", it));
        }
    }
} @test
