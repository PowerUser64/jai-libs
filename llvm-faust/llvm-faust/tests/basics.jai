#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "llvm-faust";

Binary_I32 :: #type (a: s32, b: s32) -> s32 #c_call;
Unary_I64 :: #type (n: s64) -> s64 #c_call;
Unary_F64 :: #type (x: float64) -> float64 #c_call;
Str_Len :: #type (s: *u8) -> s64 #c_call;
No_Args :: #type () -> s32 #c_call;

// Adds `add`, the same IR hello.jai builds.
add_add :: (ctx: Llvm_Context, m: Llvm_Module) -> Llvm_Value {
    b := builder_create(ctx);
    defer close(*b);
    i32 := int_type(ctx, 32);
    fn := add_function(m, "add", function_type(i32, .[i32, i32]));
    position_at_end(b, append_block(ctx, fn, "entry"));
    build_ret(b, build_add(b, function_param(fn, 0), function_param(fn, 1), "sum"));
    return fn;
}

// Adds `sum_to(n)`: 1 + 2 + ... + n, as a loop with phi nodes.
add_sum_to :: (ctx: Llvm_Context, m: Llvm_Module) -> Llvm_Value {
    b := builder_create(ctx);
    defer close(*b);
    i64 := int_type(ctx, 64);
    fn := add_function(m, "sum_to", function_type(i64, .[i64]));
    entry := append_block(ctx, fn, "entry");
    loop := append_block(ctx, fn, "loop");
    done := append_block(ctx, fn, "done");
    n := function_param(fn, 0);

    position_at_end(b, entry);
    build_br(b, loop);

    position_at_end(b, loop);
    i := build_phi(b, i64, "i");
    total := build_phi(b, i64, "total");
    next_total := build_add(b, total, i, "next_total");
    next_i := build_add(b, i, const_int(i64, 1), "next_i");
    build_cond_br(b, build_icmp(b, .SLE, next_i, n, "more"), loop, done);
    add_incoming(i, const_int(i64, 1), entry);
    add_incoming(i, next_i, loop);
    add_incoming(total, const_int(i64, 0), entry);
    add_incoming(total, next_total, loop);

    position_at_end(b, done);
    build_ret(b, next_total);
    return fn;
}

contains_text :: (haystack: string, needle: string) -> bool {
    return find_index_from_left(haystack, needle) >= 0;
}

reports_version :: (t: *Test) {
    major, minor, patch := llvm_version();
    expect_equal(major, 23);
    expect_equal(minor, 1);
    expect_equal(patch, 3);
} @test

jit_add_returns_known_values :: (t: *Test) {
    jit, error := llvm_jit_create();
    require(error == "");
    defer close(*jit);
    m := module_create(jit.llvm_context, "m");
    add_add(jit.llvm_context, m);
    expect_equal(verify_module(m), "");
    expect_equal(jit_add_module(*jit, *m), "");
    expect(m == null);
    add, lookup_error := jit_lookup(*jit, "add", Binary_I32);
    require(lookup_error == "");
    expect_equal(add(40, 2), 42);
    expect_equal(add(-7, 3), -4);
    expect_equal(add(2147483647, 1), -2147483648); // i32 wraps
} @test

jit_loop_returns_known_values :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    m := module_create(jit.llvm_context, "m");
    add_sum_to(jit.llvm_context, m);
    expect_equal(verify_module(m), "");
    expect_equal(jit_add_module(*jit, *m), "");
    sum_to := jit_lookup(*jit, "sum_to", Unary_I64);
    require(sum_to != null);
    expect_equal(sum_to(1), 1);
    expect_equal(sum_to(10), 55);
    expect_equal(sum_to(100), 5050);
    expect_equal(sum_to(100000), 5000050000);
} @test

jit_float_math :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    ctx := jit.llvm_context;
    m := module_create(ctx, "m");
    b := builder_create(ctx);
    defer close(*b);
    f64 := double_type(ctx);
    fn := add_function(m, "halve_and_add_one", function_type(f64, .[f64]));
    position_at_end(b, append_block(ctx, fn, "entry"));
    half := build_fdiv(b, function_param(fn, 0), const_real(f64, 2.0));
    build_ret(b, build_fadd(b, half, const_real(f64, 1.0)));
    expect_equal(jit_add_module(*jit, *m), "");
    f := jit_lookup(*jit, "halve_and_add_one", Unary_F64);
    require(f != null);
    expect(f(5.0) == 3.5);
    expect(f(-2.0) == 0.0);
} @test

jit_calls_libc_and_jai :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    ctx := jit.llvm_context;
    m := module_create(ctx, "m");
    b := builder_create(ctx);
    defer close(*b);
    i32 := int_type(ctx, 32);
    i64 := int_type(ctx, 64);
    ptr := ptr_type(ctx);

    strlen_fn := add_function(m, "strlen", function_type(i64, .[ptr]));
    f := add_function(m, "length_of", function_type(i64, .[ptr]));
    position_at_end(b, append_block(ctx, f, "entry"));
    build_ret(b, build_call(b, strlen_fn, .[function_param(f, 0)]));

    triple := add_function(m, "jai_triple", function_type(i32, .[i32]));
    g := add_function(m, "call_jai", function_type(i32));
    position_at_end(b, append_block(ctx, g, "entry"));
    build_ret(b, build_call(b, triple, .[const_int(i32, 14)]));

    expect_equal(verify_module(m), "");
    expect_equal(jit_define_symbol(*jit, "jai_triple", cast(*void) jai_triple), "");
    expect_equal(jit_add_module(*jit, *m), "");

    length_of := jit_lookup(*jit, "length_of", Str_Len);
    require(length_of != null);
    expect_equal(length_of("hello".data), 5);
    call_jai := jit_lookup(*jit, "call_jai", No_Args);
    require(call_jai != null);
    expect_equal(call_jai(), 42);
} @test

jai_triple :: (x: s32) -> s32 #c_call {
    return x * 3;
}

jit_errors_become_strings :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);

    missing, error := jit_lookup(*jit, "no_such_function", Unary_I64);
    expect(missing == null);
    expect(contains_text(error, "no_such_function"));

    // A second definition of the same name is refused, once a lookup has forced the first one.
    first := module_create(jit.llvm_context, "first");
    add_add(jit.llvm_context, first);
    expect_equal(jit_add_module(*jit, *first), "");
    second := module_create(jit.llvm_context, "second");
    add_add(jit.llvm_context, second);
    expect(contains_text(jit_add_module(*jit, *second), "add"));
    expect(second == null);
} @test

verifier_rejects_missing_terminator :: (t: *Test) {
    ctx := llvm_context_create();
    defer close(*ctx);
    m := module_create(ctx, "m");
    defer close(*m);
    fn := add_function(m, "bad", function_type(void_type(ctx)));
    append_block(ctx, fn, "entry"); // a block must end in a terminator; this one is empty
    expect(!verify_function(fn));
    error := verify_module(m);
    expect(contains_text(error, "terminator"));
    expect(contains_text(print_ir(m), "@bad"));
} @test

verifier_rejects_wrong_return_type :: (t: *Test) {
    ctx := llvm_context_create();
    defer close(*ctx);
    m := module_create(ctx, "m");
    defer close(*m);
    b := builder_create(ctx);
    defer close(*b);
    i32 := int_type(ctx, 32);
    fn := add_function(m, "bad", function_type(i32));
    position_at_end(b, append_block(ctx, fn, "entry"));
    build_ret(b, const_real(double_type(ctx), 1.0));
    expect(contains_text(verify_module(m), "return"));
} @test

verifier_accepts_good_ir :: (t: *Test) {
    ctx := llvm_context_create();
    defer close(*ctx);
    m := module_create(ctx, "m");
    defer close(*m);
    add_add(ctx, m);
    add_sum_to(ctx, m);
    expect_equal(verify_module(m), "");
    ir := print_ir(m);
    expect(contains_text(ir, "define i32 @add(i32 %0, i32 %1)"));
    expect(contains_text(ir, "%sum = add i32 %0, %1"));
    expect(contains_text(ir, "phi i64"));
} @test

parses_ir_and_reports_errors :: (t: *Test) {
    ctx := llvm_context_create();
    defer close(*ctx);
    m, error := parse_ir(ctx, "define i32 @seven() {\n  ret i32 7\n}\n");
    expect_equal(error, "");
    require(m != null);
    defer close(*m);
    expect(module_function(m, "seven") != null);
    expect(module_function(m, "eight") == null);
    bad, bad_error := parse_ir(ctx, "define i32 @oops( {\n");
    expect(bad == null);
    expect(bad_error.count > 0);
} @test

bitcode_round_trip :: (t: *Test) {
    ctx := llvm_context_create();
    defer close(*ctx);
    m := module_create(ctx, "m");
    defer close(*m);
    add_add(ctx, m);
    bytes := write_bitcode(m);
    defer array_free(bytes);
    require(bytes.count > 4);
    expect_equal(bytes[0], 0x42);
    expect_equal(bytes[1], 0x43); // "BC"
    back, error := parse_ir(ctx, cast(string) bytes);
    expect_equal(error, "");
    require(back != null);
    defer close(*back);
    expect(module_function(back, "add") != null);
} @test

optimizer_folds_and_keeps_results :: (t: *Test) {
    llvm_init_native_target();
    tm, error := llvm_target_machine_create();
    require(error == "");
    defer close(*tm);
    jit := llvm_jit_create();
    defer close(*jit);
    m := module_create(jit.llvm_context, "m");
    add_sum_to(jit.llvm_context, m);
    configure_module(m, tm);
    expect_equal(optimize(m, "default<O2>", tm), "");
    expect_equal(verify_module(m), "");
    expect_equal(jit_add_module(*jit, *m), "");
    sum_to := jit_lookup(*jit, "sum_to", Unary_I64);
    require(sum_to != null);
    expect_equal(sum_to(100), 5050);

    expect_equal(sum_to(100000), 5000050000);

    // Through memory and arithmetic to a constant: the optimized text must say so.
    ctx := llvm_context_create();
    defer close(*ctx);
    folded, parse_error := parse_ir(ctx, #string IR
define i32 @seven() {
  %slot = alloca i32
  store i32 5, ptr %slot
  %five = load i32, ptr %slot
  %seven = add i32 %five, 2
  ret i32 %seven
}
IR);
    expect_equal(parse_error, "");
    require(folded != null);
    defer close(*folded);
    expect(contains_text(print_ir(folded), "alloca"));
    expect_equal(optimize(folded, "default<O2>"), "");
    expect(!contains_text(print_ir(folded), "alloca"));
    expect(contains_text(print_ir(folded), "ret i32 7"));

    expect(optimize(folded, "no-such-pass").count > 0);
} @test

emits_native_object_to_memory_and_file :: (t: *Test) {
    llvm_init_native_target();
    tm, error := llvm_target_machine_create();
    require(error == "");
    defer close(*tm);
    ctx := llvm_context_create();
    defer close(*ctx);
    m := module_create(ctx, "m");
    defer close(*m);
    add_add(ctx, m);
    configure_module(m, tm);

    bytes, emit_error := emit_to_memory(tm, m);
    defer array_free(bytes);
    expect_equal(emit_error, "");
    require(bytes.count > 16);
    #if OS == .LINUX {
        expect(bytes[0] == 0x7f && bytes[1] == #char "E" && bytes[2] == #char "L" && bytes[3] == #char "F");
        #if CPU == .X64 expect_equal(bytes[18], 62);
        else expect_equal(bytes[18], 183); // e_machine
    } else #if OS == .MACOS {
        expect(bytes[0] == 0xcf && bytes[1] == 0xfa && bytes[2] == 0xed && bytes[3] == 0xfe);
    } else #if OS == .WINDOWS {
        expect(bytes[0] == 0x64 && bytes[1] == 0x86);
    }
    symbols, symbols_error := object_symbols(bytes);
    defer array_free(symbols);
    expect_equal(symbols_error, "");
    found := false;
    for symbols if it == "add" || it == "_add" found = true;
    expect(found);

    path := "llvm_faust_test_object.tmp";
    expect_equal(emit_object_file(tm, m, path), "");
    defer file_delete(path);
    from_file, ok := read_entire_file(path);
    expect(ok);
    defer free(from_file);
    expect_equal(from_file.count, bytes.count);
    expect(memcmp(from_file.data, bytes.data, bytes.count) == 0);

    assembly := emit_to_memory(tm, m, assembly = true);
    defer array_free(assembly);
    expect(contains_text(cast(string) assembly, "add"));

    bad := emit_object_file(tm, m, "/no/such/directory/x.o");
    expect(bad.count > 0);
} @test

cross_compiles_for_every_target :: (t: *Test) {
    llvm_init_all_targets();
    ctx := llvm_context_create();
    defer close(*ctx);
    Case :: struct {
        triple: string;
        magic: [] u8;
        machine_at: int;
        machine: u8;
    }
    cases := Case.[
        .{ "aarch64-unknown-linux-gnu", .[0x7f, 0x45, 0x4c, 0x46], 18, 183 },
        .{ "x86_64-unknown-linux-gnu", .[0x7f, 0x45, 0x4c, 0x46], 18, 62 },
        .{ "armv7-unknown-linux-gnueabihf", .[0x7f, 0x45, 0x4c, 0x46], 18, 40 },
        .{ "arm64-apple-macos11", .[0xcf, 0xfa, 0xed, 0xfe], 4, 0x0c },
        .{ "x86_64-pc-windows-msvc", .[0x64, 0x86], 0, 0x64 },
        .{ "wasm32-unknown-unknown", .[0x00, 0x61, 0x73, 0x6d], 0, 0x00 },
    ];
    for c: cases {
        tm, error := llvm_target_machine_create(c.triple);
        expect_equal(error, "");
        if error continue;
        defer close(*tm);
        m := module_create(ctx, "m");
        defer close(*m);
        add_add(ctx, m);
        configure_module(m, tm);
        bytes, emit_error := emit_to_memory(tm, m);
        defer array_free(bytes);
        expect_equal(emit_error, "");
        require(bytes.count > 20);
        for c.magic expect_equal(bytes[it_index], it);
        expect_equal(bytes[c.machine_at], c.machine);
    }
    _, unknown := llvm_target_machine_create("not-a-real-target");
    expect(unknown.count > 0);
} @test
