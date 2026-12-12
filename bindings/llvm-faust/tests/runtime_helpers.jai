// Code that the JIT compiles and that calls GCC's runtime, for what a processor can't do in one instruction. The whole numbers were worked out in Python.
#import "Atomics";
#import "Basic";
#import "String";
#import "Thread";
#import "Extensions/Testing";
#import "llvm-faust";

// 128 bits as two halves, the low one first.
Wide :: struct { low, high: u64; }

wide_numbers_divide :: (t: *Test) {
    #if OS != .LINUX skip(t, ONLY_LINUX);
    a := Wide.{0x4674edea40003039, 0x4000000c9f2c9cd0};              // 2^126 + 10^30 + 12345
    b := Wide.{0x3b9aca07, 0x0};                                               // 10^9 + 7
    minus_a := Wide.{0xb98b1215bfffcfc7, 0xbffffff360d3632f};
    expect_wide(t, "i128", "%z = udiv i128 %x, %y", "i128", a, b, .{0x5b0ec73106051d47, 0x112e0be98});
    expect_wide(t, "i128", "%z = urem i128 %x, %y", "i128", a, b, .{0x130c5d48, 0x0});
    expect_wide(t, "i128", "%z = sdiv i128 %x, %y", "i128", minus_a, b, .{0xa4f138cef9fae2b9, 0xfffffffeed1f4167});
    expect_wide(t, "i128", "%z = srem i128 %x, %y", "i128", minus_a, b, .{0xffffffffecf3a2b8, 0xffffffffffffffff});
} @test

// A quadruple-precision number has 112 bits after its first. 1/3 is 1.0101... times 2^-2, so its bits are fives, and the last is rounded down.
quadruple_precision_computes :: (t: *Test) {
    #if OS != .LINUX skip(t, ONLY_LINUX);
    one, two, three := Wide.{0, 0x3fff000000000000}, Wide.{0, 0x4000000000000000}, Wide.{0, 0x4000800000000000};
    third := Wide.{0x5555555555555555, 0x3ffd555555555555};
    tiny := Wide.{0, 0x3f9b000000000000};   // 2^-100, which 1 + 2^-100 keeps, and a double would lose
    expect_wide(t, "fp128", "%z = fdiv fp128 %x, %y", "fp128", one, three, third);
    expect_wide(t, "fp128", "%z = fmul fp128 %x, %y", "fp128", two, three, .{0, 0x4001800000000000});
    expect_wide(t, "fp128", "%z = fadd fp128 %x, %y", "fp128", one, tiny, .{0x1000, 0x3fff000000000000});
    expect_wide(t, "fp128", "%s = fadd fp128 %x, %y\n  %z = fsub fp128 %s, %x", "fp128", one, tiny, tiny);
    expect_wide(t, "fp128", "%c = fcmp olt fp128 %x, %y\n  %z = zext i1 %c to i128", "i128", third, one, .{1, 0});
    expect_wide(t, "fp128", "%d = fptrunc fp128 %x to double\n  %i = bitcast double %d to i64\n  %z = zext i64 %i to i128", "i128", third, one, .{0x3fd5555555555555, 0});
    expect_wide(t, "i128", "%z = sitofp i128 %x to fp128", "fp128", .{~cast(u64) 2, ~cast(u64) 0}, one, .{0, 0xc000800000000000});   // -3
} @test

// GCC 11 has no procedures for these on x64, so the module brings its own.
short_floats_round_once :: (t: *Test) {
    #if OS != .LINUX skip(t, ONLY_LINUX);
    // 1 + 2^-11 + 2^-40 is just above the middle between 1 and the next half, 1 + 2^-10. Rounding to a float first would lose the 2^-40, and the tie would go down to 1.
    expect_half(t, "half", 0x3ff0020000001000, 0x3c01);
    expect_half(t, "half", 0x3ff0020000000000, 0x3c00);   // the middle itself goes to the even one
    expect_half(t, "half", 0x40effdffffffffff, 0x7bff);   // just under 65520: the largest half, 65504
    expect_half(t, "half", 0x40effe0000000000, 0x7c00);   // 65520: infinity
    expect_half(t, "half", 0xbe70000000000000, 0x8001);   // -2^-24, the smallest
    // The same for bfloat, which has 7 bits after its first: the middle is 2^-8.
    expect_half(t, "bfloat", 0x3ff0100000000001, 0x3f81);
    expect_half(t, "bfloat", 0x3ff0100000000000, 0x3f80);
} @test

// A module's own procedure is taken, and not the archive's.
a_programs_own_helper_is_used :: (t: *Test) {
    #if OS == .MACOS skip(t, "for Linux and Windows: nobody has tried macOS");
    own := "define i128 @__udivti3(i128 %a, i128 %b) {\n  ret i128 7\n}\n";
    // On Windows, LLVM passes the addresses of both numbers, and takes the result from xmm0.
    #if OS == .WINDOWS own = "define <2 x i64> @__udivti3(ptr %a, ptr %b) {\n  ret <2 x i64> <i64 7, i64 0>\n}\n";
    expect_wide(t, "i128", "%z = udiv i128 %x, %y", "i128", .{100, 1}, .{3, 1}, .{7, 0}, own);
} @test

// Also when compiled code has used the archive's before, and one given with jit_define_symbol.
a_programs_own_helper_can_come_later :: (t: *Test) {
    #if OS != .LINUX skip(t, ONLY_LINUX);
    jit, error := llvm_jit_create();
    require(error == "", error);
    defer close(*jit);
    divide :: (t: *Test, jit: *Llvm_Jit, name: string, want: u64) {
        m, parse_error := parse_ir(jit.llvm_context, join("define void @", name, "(ptr %a, ptr %b, ptr %r) {\n  %x = load i128, ptr %a, align 8\n  %y = load i128, ptr %b, align 8\n  %z = udiv i128 %x, %y\n  %d = load double, ptr %a\n  %h = fptrunc double %d to half\n  store i128 %z, ptr %r, align 8\n  store half %h, ptr %r\n  store i128 %z, ptr %r, align 8\n  ret void\n}\n",, temp));
        require(parse_error == "", parse_error);
        require(jit_add_module(jit, *m) == "");
        f, lookup_error := jit_lookup(jit, name, Two_In);
        require(lookup_error == "", lookup_error);
        x, y, r := Wide.{100, 0}, Wide.{3, 0}, Wide.{};
        f(*x, *y, *r);
        expect_equal(r.low, want);
    }
    divide(t, *jit, "first", 33);
    expect_equal(jit_define_symbol(*jit, "__udivti3", cast(*void) always_seven), "");
    divide(t, *jit, "second", 7);
    // One of those that the module brings for x64 has been compiled by now. This module has its own, which gives 1 for everything.
    #if CPU == .X64 {
        m, parse_error := parse_ir(jit.llvm_context, "define half @__truncdfhf2(double %x) {\n  ret half 0xH3C00\n}\ndefine void @third(ptr %a, ptr %b, ptr %r) {\n  %d = load double, ptr %a\n  %h = fptrunc double %d to half\n  store half %h, ptr %r\n  ret void\n}\n");
        require(parse_error == "", parse_error);
        expect_equal(jit_add_module(*jit, *m), "");
        f, lookup_error := jit_lookup(*jit, "third", Two_In);
        require(lookup_error == "", lookup_error);
        two, got: u64 = 0x4000000000000000, 0;
        f(*two, *two, *got);
        expect_equal(got, 0x3c00);
    }
} @test

// LLVM's JIT compiles on the thread that asks. Two of them mustn't compile at the same time, and the archive's helpers are compiled too.
helpers_are_found_from_several_threads :: (t: *Test) {
    #if OS != .LINUX skip(t, ONLY_LINUX);
    for round: 1..40 {
        jit, error := llvm_jit_create();
        require(error == "", error);
        defer close(*jit);
        jobs: [8] Lookup;
        threads: [8] Thread;
        start := false;
        for * jobs {
            it.jit = *jit;
            it.name = tprint("f%", it_index);
            it.start = *start;
            body := ifx it_index & 1 then "%d = load double, ptr %a\n  %h = fptrunc double %d to bfloat\n  store bfloat %h, ptr %r" else "%x = load i128, ptr %a, align 8\n  %z = udiv i128 %x, 3\n  store i128 %z, ptr %r, align 8";
            m, parse_error := parse_ir(jit.llvm_context, join("define void @", it.name, "(ptr %a, ptr %b, ptr %r) {\n  ", body, "\n  ret void\n}\n",, temp));
            require(parse_error == "", parse_error);
            require(jit_add_module(*jit, *m) == "");
        }
        for * threads {
            thread_init(it, look_up);
            it.data = *jobs[it_index];
            thread_start(it);
        }
        atomic_store(*start, true);
        for * threads {
            while !thread_is_done(it) sleep_milliseconds(1);
            thread_deinit(it);
        }
        for jobs expect_equal(it.result, cast(u64) ifx it_index & 1 then 0x3f80 else 100);
    }
} @test

// Windows' runtime has no such procedures, and the module brings them only on Linux. Then the lookup says so, and nothing crashes.
a_missing_helper_is_an_error_on_windows :: (t: *Test) {
    #if OS != .WINDOWS skip(t, "for Windows");
    jit, error := llvm_jit_create();
    require(error == "", error);
    defer close(*jit);
    m, parse_error := parse_ir(jit.llvm_context, "define i128 @f(i128 %a, i128 %b) {\n  %z = udiv i128 %a, %b\n  ret i128 %z\n}\n");
    require(parse_error == "", parse_error);
    require(jit_add_module(*jit, *m) == "");
    f, lookup_error := jit_lookup(*jit, "f", Two_In);
    expect(lookup_error != "");
    expect(f == null);
} @test

// arm64's atomics can be calls, so that a program chooses the newer instructions at run time.
arm64_atomics_out_of_line :: (t: *Test) {
    #if CPU != .ARM64 || OS != .LINUX skip(t, "for arm64 on Linux");
    expect_wide(t, "i64", "%o = atomicrmw add ptr %a, i64 %y acq_rel\n  %n = load i64, ptr %a\n  %p = cmpxchg ptr %a, i64 %n, i64 5 seq_cst seq_cst\n  %l = load i64, ptr %a\n  %w = zext i64 %l to i128\n  %h = zext i64 %n to i128\n  %s = shl i128 %h, 64\n  %z = or i128 %w, %s",
                "i128", .{40, 0}, .{2, 0}, .{5, 42}, attributes = "\"target-features\"=\"+outline-atomics,-lse\"");
} @test

#scope_file

ONLY_LINUX :: "for Linux: elsewhere the module brings no such procedures";

Lookup :: struct {
    jit: *Llvm_Jit;
    name: string;
    start: *bool;
    result: u64;
}

look_up :: (thread: *Thread) -> s64 {
    job := cast(*Lookup) thread.data;
    while !atomic_load(job.start) {}
    f, error := jit_lookup(job.jit, job.name, Two_In);
    if error return 1;
    // As a double this is 1 and a bit, whose bfloat is 1. As a whole number, 300.
    x := ifx begins_with(job.name, "f") && (job.name[1] & 1) then Wide.{0x3ff0000000000001, 0} else Wide.{300, 0};
    result: Wide;
    f(*x, *x, *result);
    job.result = result.low;
    return 0;
}

always_seven :: (a_low: u64, a_high: u64, b_low: u64, b_high: u64) -> Wide #c_call {
    return .{7, 0};
}

Two_In :: #type (a: *void, b: *void, result: *void) -> void #c_call;

// Compiles `body`, which has %x and %y, loaded from `a` and `b`, and makes %z.
compute :: (t: *Test, type: string, body: string, result_type: string, a: *void, b: *void, result: *void, before := "", attributes := "") {
    jit, error := llvm_jit_create();
    require(error == "", error);
    defer close(*jit);
    text := join(before, "define void @f(ptr %a, ptr %b, ptr %r) ", attributes, " {\n  %x = load ", type, ", ptr %a, align 8\n  %y = load ", type, ", ptr %b, align 8\n  ", body,
                 "\n  store ", result_type, " %z, ptr %r, align 8\n  ret void\n}\n",, temp);
    m, parse_error := parse_ir(jit.llvm_context, text);
    require(parse_error == "", parse_error);
    require(jit_add_module(*jit, *m) == "");
    f, lookup_error := jit_lookup(*jit, "f", Two_In);
    require(lookup_error == "", lookup_error);
    f(a, b, result);
}

expect_wide :: (t: *Test, type: string, body: string, result_type: string, a: Wide, b: Wide, want: Wide, before := "", attributes := "", loc := #caller_location) {
    x, y, got := a, b, Wide.{};
    compute(t, type, body, result_type, *x, *y, *got, before, attributes);
    expect_equal(got.low, want.low, loc = loc);
    expect_equal(got.high, want.high, loc = loc);
}

// `double_bits` as a double, made a half or bfloat.
expect_half :: (t: *Test, type: string, double_bits: u64, want: u16, loc := #caller_location) {
    x, got := double_bits, cast(u16) 0;
    compute(t, "double", join("%z = fptrunc double %x to ", type,, temp), type, *x, *x, *got);
    expect_equal(got, want, loc = loc);
}
