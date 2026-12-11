// Test input for check.jai (self-test), with the other files in this folder. Not compiled: every line with an `expect: P<n>`
// comment must be found, and nothing else.
// Lines without a marker are the forms both compilers accept, or a pattern hidden in a comment or a string.

// --- P1: #assert with parentheses and a message
#assert(size_of(u32) == 4, "u32 is four bytes");   // expect: P1
#assert (size_of(u16) == 2, "u16");                // expect: P1
#assert(offset_of(Foo, "x") == 0, "x first");     // expect: P1 P11
#assert size_of(u32) == 4 "accepted form";
#assert(size_of(u32) == 4);
#assert(offset_of(Foo, "x") == 0);                // expect: P11
#assert offset_of(Foo, "x") == 0;                 // expect: P11
// #assert(false, "in a comment");
/* #assert(false, "in a block comment /* nested */ still a comment"); */
text :: "#assert(false, \"in a string\")";
code :: #string END
#assert(false, "in a here-string");
END;
main1 :: () {
    #assert(type_of(x) == int, "inside a procedure");   // expect: P1
}

// --- P2: return forwarding several values
pair :: () -> int, string { return 7, "seven"; }
forward :: () -> int, string { return pair(); }   // expect: P2
forward_named :: () -> (n: int, s: string) {
    if true return pair();   // expect: P2
    n, s := pair();
    return n, s;
}
forward_ok :: () -> int, string { n, s := pair(); return n, s; }
single :: () -> int { return other(); }
nested :: () -> int, bool {
    inner :: () -> int { return compute(); }
    f := (x: int) -> int { return x + 1; };
    return inner(), true;
}
with_must :: (x: int) -> int, bool #must {
    return twice(x);   // expect: P2
}
expand_two :: () -> int, int #expand {
    `return 1, 2;   // expect: P12
}
proc_field_args :: (cb: (x: int) -> int, user: *void) -> int { return cb(1); }
// return pair(); in a comment
returns_string :: () -> string, bool { return "return pair();", true; }

// --- P3: varargs on #c_call
log_c :: (format: *u8, args: ..Any) #c_call { }                 // expect: P3
log_c2 :: (level: s32, args: .. *u8) -> s32 #c_call { return 0; } // expect: P3
Logger :: #type (format: *u8, args: ..Any) #c_call;             // expect: P3
snprintf :: (buffer: *u8, size: u64, format: *u8, args: ..Any) -> s32 #foreign crt;
printf_c :: (format: *u8, args: ..Any) -> s32 #c_call #foreign crt "printf";
vlog :: (format: *u8, args: ..Any) { }
c_ok :: (x: s32) -> s32 #c_call { return x; }

// --- P4: #align on a procedure type
Table :: struct {
    pad: u8;
    get: () -> s32 #c_call #align 8;   // expect: P4
    set: (v: s32) #c_call #align 8;    // expect: P4
    ok: () -> s32 #c_call;
    wide: u64 #align 16;
    data: [4] u8 #align 4;
}

// --- P5: scope directive in an #expand body
add_three :: (x: *int) #expand {
    #scope_file   // expect: P5
    x.* += 3;
}
Three :: struct { values: [3] int; }
for_expansion :: (t: *Three, body: Code, flags: For_Flags) #expand {
    if true {
        #scope_module   // expect: P5
    }
    for i: 0..2 { `it := t.values[i]; `it_index := i; #insert body; }
}
plain :: () { x := 1; }
#scope_file
after_expand :: () { }
#scope_export

// --- P6: #module_parameters inside #if
#if true {
    #module_parameters(FLAG := false);   // expect: P6
}
#if OS == .LINUX #module_parameters(LEVEL := 1);   // expect: P6
#module_parameters(TOP := 1);

// --- P7: NewArray with a named argument
arrays :: () {
    a := NewArray(4, int, initialized = false);   // expect: P7
    b := NewArray(count = 4, int);                 // expect: P7
    c := NewArray(4, int, false);
    d := NewArray(4, int, x == 1);
    e := NewArray(4, int, f(initialized = false));
    s :: "NewArray(4, int, initialized = false)";
    g := New(Pair, initialized = false);           // expect: P7
    h := New(Pair);
    k := New(Pair,, allocator = temp);
    l := NewArray(4, int, false,, allocator = temp);
    m := NewArray(1, Pair, false);
}

// --- P9: names and notes only Jacket has
#if BUILD_OS == .LINUX host_is_linux :: true;   // expect: P9
host_cpu :: () -> bool { return BUILD_CPU == .X64; }   // expect: P9
timed :: () { black_box(1); }   // expect: P9
qualified :: Basic.BUILD_OS;   // expect: P9
both :: () { #if #exists(BUILD_OS) && BUILD_CPU == .X64 { } }   // expect: P9
atomic_load_order :: (pointer: *$T, order: s64) -> T #intrinsic;   // expect: P9
atomic_store_order :: (pointer: *$T, value: T, order: s64) { atomic_store(pointer, value); }
loads :: (p: *int) -> int { return atomic_load_order(p, 1); }
filled :: (sql: string, args: ..Any) { } @Interpolates("sql")   // expect: P9
SYMBOL :: ".globl x"; @Module_Asm   // expect: P9
#if #exists(BUILD_OS) has_it :: true;
names_text :: "BUILD_OS black_box @Interpolates"; // BUILD_OS
member :: (x: Thing) -> int { return x.black_box; } @test

// --- P10: Jacket's Extensions in a library module
#import "Extensions/Environment";   // expect: P10
Regex :: #import "Extensions/Regex";   // expect: P10
#if #exists(BUILD_OS) && LEVEL > 1 {
    atomic_exchange_order :: (pointer: *$T, value: T, order: s64) -> T #intrinsic;
    gated :: (sql: string, args: ..Any) { } @Interpolates("sql")
    Gated_Json :: #import "Extensions/Json";
    #if OS == .LINUX { Gated_Toml :: #import "Extensions/Toml"; }
} else {
    Else_Json :: #import "Extensions/Json";   // expect: P10
    atomic_exchange_order :: (pointer: *$T, value: T, order: s64) -> T #intrinsic;   // expect: P9
}
#if !#exists(BUILD_OS) { Not_Json :: #import "Extensions/Json"; }   // expect: P10
#if #exists(BUILD_OS) || LEVEL > 1 { Or_Json :: #import "Extensions/Json"; }   // expect: P10
#if true { atomic_fetch_nand_order :: (pointer: *$T, value: T, order: s64) -> T #intrinsic; }   // expect: P9
extensions_text :: "#import \"Extensions/Json\"";

// --- P8: system libraries without the lib prefix
m_lib :: #system_library "m";                               // expect: P8
#if OS == .LINUX dl_lib :: #system_library,link_always "dl";  // expect: P8
#if OS == .LINUX pt_lib :: #library,system "pthread";        // expect: P8
#if OS == .LINUX pt2 :: #library,system,link_always "pthread"; // expect: P8
#if OS == .MACOS cxx :: #library,system,link_always "c++";   // expect: P8
#if OS == .MACOS cf :: #system_library "CoreFoundation";
#if OS == .WINDOWS k32 :: #system_library "kernel32";
#if OS == .LINUX libm :: #system_library "libm";
#if OS == .LINUX m_versioned :: #system_library "libstdc++.so.6";
local_lib :: #library "m";
#if OS == .WINDOWS {
    user32 :: #system_library "user32";
    #if CPU == .X64 {
        gdi32 :: #system_library "gdi32";
    }
} else #if OS == .MACOS {
    appkit :: #system_library "AppKit";
    objc :: #system_library "objc";   // expect: P8
} else {
    rt :: #system_library "rt";       // expect: P8
    c :: #system_library "libc";
}
#if OS == .LINUX || OS == .MACOS {
    pthread :: #system_library "pthread";   // expect: P8
} else {
    ws2 :: #system_library "ws2_32";
}
#if OS != .WINDOWS {
    iconv :: #system_library "iconv";   // expect: P8
} else {
    secur32 :: #system_library "secur32";
}
#if OS == .WINDOWS sec :: #system_library "advapi32";
else #if OS == .MACOS cf2 :: #system_library "Security";
else z :: #system_library "z";   // expect: P8
#if OS == .WINDOWS && CPU == .X64 a32 :: #system_library "advapi32";
else #if OS == .WINDOWS a64 :: #system_library "ole32";
#if OS == .WINDOWS || CPU == .ARM64 maybe :: #system_library "ole32";   // expect: P8
lib_text :: "#system_library \"m\"";
// m2 :: #system_library "m";
libs_in_proc :: () {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
    } else {
        libc :: #system_library "c";   // expect: P8
    }
}

// --- P11: offset_of and align_of
aligned :: () -> int { return align_of(Table) + x.align_of(1); }   // expect: P11
offset_text :: "offset_of(T, \"a\")";   // offset_of(T, "a")

// --- P12: a backticked return
newer :: () #expand { return,invoker 1; `name := 2; }
older :: () #expand { if x `return; }   // expect: P12

// --- P13: format strings
formats :: () {
    a := tprint("100%");            // expect: P13
    print("100%%\n");               // expect: P13
    print_to_builder(*b, "% %", 1); // expect: P13
    c := tprint("%3", 1, f(2, 3));  // expect: P13
    d := tprint("% \%", 1);
    e := tprint("%%", 1, 2);
    f := tprint("%", "%%",, temp);
    g := tprint("% %", ..arguments);
    h := tprint("%2 %", 1, 2, 3);
    i := tprint(format, 1);
    print("%\n", 1, to_standard_error = true);
    print("plain\n");
}

// A scope directive has no `;`, and a note doesn't start a statement: the #if after each still counts.
#scope_file
#if OS == .WINDOWS {
    scoped_kernel32 :: #system_library "kernel32";
}
noted :: (t: *Test) {
} @test
#if OS == .WINDOWS {
    noted_kernel32 :: #system_library "kernel32";
}
#scope_export

// #load: the loaded files get the systems of their #load sites (see the files in this folder).
#if OS == .WINDOWS #load "windows_only.jai";
else #if OS == .MACOS #load "macos_only.jai";
#load "anywhere.jai";
