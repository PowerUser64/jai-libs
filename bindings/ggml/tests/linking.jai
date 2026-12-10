// What linking the archive leaves in a program, checked on the test program itself.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "ggml";

// The program's stack isn't executable: PT_GNU_STACK has no PF_X. The merged object's note says so (see tools/native.jai).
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

// The program asks the dynamic linker for no C++ runtime and no ggml: its DT_NEEDED entries name only system C libraries.
// libstdc++, libgcc_eh and libgcc are inside the archive, private.
needs_no_cpp_runtime :: (t: *Test) {
    _ := ggml_cpu_variant();   // so that the archive is linked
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
            expect(!contains(it, "stdc++") && !contains(it, "libgcc_s") && !contains(it, "c++") && !contains(it, "ggml"), tprint("the program needs %", it));
        }
    }
} @test
