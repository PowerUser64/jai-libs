// Every build_* wrapper, through the JIT, one test per group: each function is run on inputs whose results are known
// from the C/LLVM semantics of the instruction (two's complement wrapping, truncating division, IEEE 754), so a wrapper
// that calls the wrong LLVM builder gives a wrong number.
#import "Basic";
#import "String";
#import "Math";
#import "Extensions/Testing";
#import "llvm-faust";

Bi_I32 :: #type (a: s32, b: s32) -> s32 #c_call;
Un_I32 :: #type (a: s32) -> s32 #c_call;
Bi_F64 :: #type (a: float64, b: float64) -> float64 #c_call;
Un_F64 :: #type (a: float64) -> float64 #c_call;
F64_To_I32 :: #type (a: float64) -> s32 #c_call;
F64_To_I64 :: #type (a: float64) -> s64 #c_call;
F64_To_F32 :: #type (a: float64) -> float32 #c_call;
F32_To_F64 :: #type (a: float32) -> float64 #c_call;
I32_To_I64 :: #type (a: s32) -> s64 #c_call;
I32_To_F64 :: #type (a: s32) -> float64 #c_call;
I64_To_I32 :: #type (a: s64) -> s32 #c_call;
F64_Cmp :: #type (a: float64, b: float64) -> s32 #c_call;
Ptr_To_I64 :: #type (p: *void) -> s64 #c_call;
I64_Load :: #type (address: s64) -> s32 #c_call;
Sum3 :: #type (p: *s64) -> s64 #c_call;
Store_At :: #type (p: *s64, index: s64, value: s64) #c_call;
Apply :: #type (fn: *void, x: s32) -> s32 #c_call;

// A JIT with a context, a module and a builder; [finish] hands the module to the JIT.
Bench :: struct {
    jit: Llvm_Jit;
    ctx: Llvm_Context;
    m: Llvm_Module;
    b: Llvm_Builder;
}

open_bench :: (t: *Test) -> Bench {
    bench: Bench;
    error: string;
    bench.jit, error = llvm_jit_create();
    assert(error == "", "llvm_jit_create: %", error);
    bench.ctx = bench.jit.llvm_context;
    bench.m = module_create(bench.ctx, "builders");
    bench.b = builder_create(bench.ctx);
    return bench;
}

close :: (bench: *Bench) {
    close(*bench.b);
    close(*bench.jit);
}

// Adds a function and puts the builder at the end of its entry block.
begin :: (bench: Bench, name: string, result: Llvm_Type, params: [] Llvm_Type) -> Llvm_Value {
    fn := add_function(bench.m, name, function_type(result, params));
    position_at_end(bench.b, append_block(bench.ctx, fn, "entry"));
    return fn;
}

finish :: (t: *Test, bench: *Bench) {
    expect_equal(verify_module(bench.m), "");
    require(jit_add_module(*bench.jit, *bench.m) == "");
}

look_up :: (bench: *Bench, name: string, $T: Type) -> T {
    f, error := jit_lookup(*bench.jit, name, T);
    assert(error == "" && f != null, "no % in the JIT: %", name, error);
    return f;
}

jit_integer_arithmetic :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    i32 := int_type(bench.ctx, 32);
    two := Llvm_Type.[i32, i32];
    fn: Llvm_Value;
    fn = begin(bench, "sub", i32, two);  build_ret(b, build_sub(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "mul", i32, two);  build_ret(b, build_mul(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "sdiv", i32, two); build_ret(b, build_sdiv(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "udiv", i32, two); build_ret(b, build_udiv(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "srem", i32, two); build_ret(b, build_srem(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "urem", i32, two); build_ret(b, build_urem(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "neg", i32, .[i32]); build_ret(b, build_neg(b, function_param(fn, 0)));
    finish(t, *bench);

    sub := look_up(*bench, "sub", Bi_I32);
    expect_equal(sub(5, 8), -3);
    expect_equal(sub(-2147483648, 1), 2147483647); // wraps
    mul := look_up(*bench, "mul", Bi_I32);
    expect_equal(mul(-6, 7), -42);
    expect_equal(mul(65536, 65536), 0); // 2^32 wraps to 0
    // Division truncates toward zero; the remainder takes the dividend's sign. Unsigned, -7 is 2^32 - 7 = 4294967289.
    sdiv := look_up(*bench, "sdiv", Bi_I32);
    expect_equal(sdiv(-7, 2), -3);
    expect_equal(sdiv(7, -2), -3);
    udiv := look_up(*bench, "udiv", Bi_I32);
    expect_equal(udiv(-7, 2), 2147483644);
    expect_equal(udiv(7, 2), 3);
    srem := look_up(*bench, "srem", Bi_I32);
    expect_equal(srem(-7, 10), -7);
    expect_equal(srem(7, -2), 1);
    urem := look_up(*bench, "urem", Bi_I32);
    expect_equal(urem(-7, 10), 9);
    expect_equal(urem(7, 2), 1);
    neg := look_up(*bench, "neg", Un_I32);
    expect_equal(neg(5), -5);
    expect_equal(neg(-2147483648), -2147483648);
} @test

jit_bitwise :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    i32 := int_type(bench.ctx, 32);
    two := Llvm_Type.[i32, i32];
    fn: Llvm_Value;
    fn = begin(bench, "and", i32, two);  build_ret(b, build_and(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "or", i32, two);   build_ret(b, build_or(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "xor", i32, two);  build_ret(b, build_xor(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "shl", i32, two);  build_ret(b, build_shl(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "lshr", i32, two); build_ret(b, build_lshr(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "ashr", i32, two); build_ret(b, build_ashr(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "not", i32, .[i32]); build_ret(b, build_not(b, function_param(fn, 0)));
    finish(t, *bench);

    and := look_up(*bench, "and", Bi_I32);
    expect_equal(and(0xF0F0, 0x0FF0), 0x00F0);
    or := look_up(*bench, "or", Bi_I32);
    expect_equal(or(0xF0F0, 0x0FF0), 0xFFF0);
    xor := look_up(*bench, "xor", Bi_I32);
    expect_equal(xor(0xF0F0, 0x0FF0), 0xFF00);
    shl := look_up(*bench, "shl", Bi_I32);
    expect_equal(shl(3, 4), 48);
    expect_equal(shl(1, 31), -2147483648);
    // -16 is 0xFFFFFFF0: shifted right 2, logically 0x3FFFFFFC, arithmetically 0xFFFFFFFC.
    lshr := look_up(*bench, "lshr", Bi_I32);
    expect_equal(lshr(-16, 2), 0x3FFF_FFFC);
    expect_equal(lshr(64, 3), 8);
    ashr := look_up(*bench, "ashr", Bi_I32);
    expect_equal(ashr(-16, 2), -4);
    expect_equal(ashr(64, 3), 8);
    not := look_up(*bench, "not", Un_I32);
    expect_equal(not(5), -6);
    expect_equal(not(0), -1);
} @test

jit_float_arithmetic :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    f64 := double_type(bench.ctx);
    two := Llvm_Type.[f64, f64];
    fn: Llvm_Value;
    fn = begin(bench, "fsub", f64, two); build_ret(b, build_fsub(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "fmul", f64, two); build_ret(b, build_fmul(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "frem", f64, two); build_ret(b, build_frem(b, function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "fneg", f64, .[f64]); build_ret(b, build_fneg(b, function_param(fn, 0)));
    finish(t, *bench);

    // All exact in binary floating point.
    fsub := look_up(*bench, "fsub", Bi_F64);
    expect(fsub(1.5, 4) == -2.5);
    fmul := look_up(*bench, "fmul", Bi_F64);
    expect(fmul(1.5, 4) == 6);
    expect(fmul(-0.5, 0.5) == -0.25);
    // frem is C's fmod: the result has the dividend's sign.
    frem := look_up(*bench, "frem", Bi_F64);
    expect(frem(7.5, 2) == 1.5);
    expect(frem(-7.5, 2) == -1.5);
    fneg := look_up(*bench, "fneg", Un_F64);
    expect(fneg(2.5) == -2.5);
    zero := fneg(0);
    expect((cast(*u64) *zero).* == 0x8000_0000_0000_0000, "fneg(0) should be -0.0"); // a sign flip, not 0 - x
} @test

jit_comparisons_and_select :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    i32 := int_type(bench.ctx, 32);
    f64 := double_type(bench.ctx);
    fn: Llvm_Value;
    // The smaller of two, signed and unsigned: -1 is the smallest signed and the largest unsigned.
    fn = begin(bench, "smin", i32, .[i32, i32]);
    build_ret(b, build_select(b, build_icmp(b, .SLT, function_param(fn, 0), function_param(fn, 1)), function_param(fn, 0), function_param(fn, 1)));
    fn = begin(bench, "umin", i32, .[i32, i32]);
    build_ret(b, build_select(b, build_icmp(b, .ULT, function_param(fn, 0), function_param(fn, 1)), function_param(fn, 0), function_param(fn, 1)));
    // Ordered and unordered less-than: NaN makes the ordered one false and the unordered one true.
    fn = begin(bench, "olt", i32, .[f64, f64]);
    build_ret(b, build_zext(b, build_fcmp(b, .OLT, function_param(fn, 0), function_param(fn, 1)), i32));
    fn = begin(bench, "ult", i32, .[f64, f64]);
    build_ret(b, build_zext(b, build_fcmp(b, .ULT, function_param(fn, 0), function_param(fn, 1)), i32));
    finish(t, *bench);

    smin := look_up(*bench, "smin", Bi_I32);
    expect_equal(smin(-1, 1), -1);
    expect_equal(smin(3, 2), 2);
    umin := look_up(*bench, "umin", Bi_I32);
    expect_equal(umin(-1, 1), 1);
    expect_equal(umin(3, 2), 2);
    nan := FLOAT64_NAN;
    olt := look_up(*bench, "olt", F64_Cmp);
    ult := look_up(*bench, "ult", F64_Cmp);
    expect_equal(olt(1, 2), 1);
    expect_equal(olt(2, 1), 0);
    expect_equal(olt(nan, 1), 0);
    expect_equal(ult(1, 2), 1);
    expect_equal(ult(2, 1), 0);
    expect_equal(ult(nan, 1), 1);
} @test

jit_memory :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    ctx := bench.ctx;
    i32 := int_type(ctx, 32);
    i64 := int_type(ctx, 64);
    ptr := ptr_type(ctx);
    // fill(x): a [4 x i32] on the stack, element k set to x + 10k, then element 2 read back: x + 20.
    array4 := array_type(i32, 4);
    fn := begin(bench, "fill", i32, .[i32]);
    slots := build_alloca(b, array4, "slots");
    for k: 0..3 {
        at := build_gep(b, array4, slots, .[const_int(i32, 0), const_int(i32, k)]);
        build_store(b, build_add(b, function_param(fn, 0), const_int(i32, 10 * k)), at);
    }
    build_ret(b, build_load(b, i32, build_gep(b, array4, slots, .[const_int(i32, 0), const_int(i32, 2)])));
    // sum3(p): p[0] + p[1] + p[2], as s64s.
    fn = begin(bench, "sum3", i64, .[ptr]);
    total := build_load(b, i64, function_param(fn, 0));
    for k: 1..2 total = build_add(b, total, build_load(b, i64, build_gep(b, i64, function_param(fn, 0), .[const_int(i64, k)])));
    build_ret(b, total);
    // store_at(p, i, v): p[i] = v, returning nothing.
    fn = begin(bench, "store_at", void_type(ctx), .[ptr, i64, i64]);
    build_store(b, function_param(fn, 2), build_gep(b, i64, function_param(fn, 0), .[function_param(fn, 1)]));
    build_ret(b);
    finish(t, *bench);

    fill := look_up(*bench, "fill", Un_I32);
    expect_equal(fill(5), 25);
    expect_equal(fill(-20), 0);
    values := s64.[100, 20, 3, 7];
    sum3 := look_up(*bench, "sum3", Sum3);
    expect_equal(sum3(values.data), 123);
    store_at := look_up(*bench, "store_at", Store_At);
    store_at(values.data, 2, -9);
    expect(values[0] == 100 && values[1] == 20 && values[2] == -9 && values[3] == 7, tprint("%", values));
} @test

jit_casts :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    ctx := bench.ctx;
    i32 := int_type(ctx, 32);
    i64 := int_type(ctx, 64);
    f32 := float_type(ctx);
    f64 := double_type(ctx);
    ptr := ptr_type(ctx);
    fn: Llvm_Value;
    fn = begin(bench, "trunc", i32, .[i64]);       build_ret(b, build_trunc(b, function_param(fn, 0), i32));
    fn = begin(bench, "zext", i64, .[i32]);        build_ret(b, build_zext(b, function_param(fn, 0), i64));
    fn = begin(bench, "sext", i64, .[i32]);        build_ret(b, build_sext(b, function_param(fn, 0), i64));
    fn = begin(bench, "si_to_fp", f64, .[i32]);    build_ret(b, build_si_to_fp(b, function_param(fn, 0), f64));
    fn = begin(bench, "ui_to_fp", f64, .[i32]);    build_ret(b, build_ui_to_fp(b, function_param(fn, 0), f64));
    fn = begin(bench, "fp_to_si", i32, .[f64]);    build_ret(b, build_fp_to_si(b, function_param(fn, 0), i32));
    fn = begin(bench, "fp_to_ui", i32, .[f64]);    build_ret(b, build_fp_to_ui(b, function_param(fn, 0), i32));
    fn = begin(bench, "fp_ext", f64, .[f32]);      build_ret(b, build_fp_ext(b, function_param(fn, 0), f64));
    fn = begin(bench, "fp_trunc", f32, .[f64]);    build_ret(b, build_fp_trunc(b, function_param(fn, 0), f32));
    fn = begin(bench, "bitcast", i64, .[f64]);     build_ret(b, build_bitcast(b, function_param(fn, 0), i64));
    fn = begin(bench, "ptr_to_int", i64, .[ptr]);  build_ret(b, build_ptr_to_int(b, function_param(fn, 0), i64));
    fn = begin(bench, "load_at", i32, .[i64]);     build_ret(b, build_load(b, i32, build_int_to_ptr(b, function_param(fn, 0), ptr)));
    finish(t, *bench);

    trunc := look_up(*bench, "trunc", I64_To_I32);
    expect_equal(trunc(0x1_0000_0005), 5);
    expect_equal(trunc(0xFFFF_FFFF), -1);
    zext := look_up(*bench, "zext", I32_To_I64);
    expect_equal(zext(-1), 4294967295);
    sext := look_up(*bench, "sext", I32_To_I64);
    expect_equal(sext(-1), -1);
    expect_equal(sext(7), 7);
    si_to_fp := look_up(*bench, "si_to_fp", I32_To_F64);
    expect(si_to_fp(-3) == -3.0);
    ui_to_fp := look_up(*bench, "ui_to_fp", I32_To_F64);
    expect(ui_to_fp(-1) == 4294967295.0);
    // Conversions to integers truncate toward zero. 3e9 fits in an unsigned 32 bits, 0xB2D05E00, which as signed is
    // 3000000000 - 2^32.
    fp_to_si := look_up(*bench, "fp_to_si", F64_To_I32);
    expect_equal(fp_to_si(-3.7), -3);
    expect_equal(fp_to_si(2.9), 2);
    fp_to_ui := look_up(*bench, "fp_to_ui", F64_To_I32);
    expect_equal(fp_to_ui(3000000000.0), -1294967296);
    expect_equal(fp_to_ui(2.9), 2);
    // The float nearest 0.1 is 0x3DCCCCCD, exactly 0.100000001490116119384765625.
    fp_ext := look_up(*bench, "fp_ext", F32_To_F64);
    expect(fp_ext(0.1) == 0.100000001490116119384765625);
    fp_trunc := look_up(*bench, "fp_trunc", F64_To_F32);
    tenth := fp_trunc(0.1);
    expect_equal((cast(*u32) *tenth).*, 0x3DCC_CCCD);
    // IEEE 754 doubles: 1 is 0x3FF0 0000 0000 0000, -2 is 0xC000 0000 0000 0000.
    bitcast := look_up(*bench, "bitcast", F64_To_I64);
    expect_equal(bitcast(1.0), 0x3FF0_0000_0000_0000);
    expect(cast,no_check(u64) bitcast(-2.0) == 0xC000_0000_0000_0000, "bitcast(-2.0)");
    value: s32 = 1234567;
    ptr_to_int := look_up(*bench, "ptr_to_int", Ptr_To_I64);
    expect_equal(ptr_to_int(*value), cast(s64) *value);
    load_at := look_up(*bench, "load_at", I64_Load);
    expect_equal(load_at(cast(s64) *value), 1234567);
} @test

builders_double :: (x: s32) -> s32 #c_call { return x * 2; }

// The call-through-a-pointer form of build_call, and build_unreachable on a path that's never taken.
jit_indirect_calls_and_unreachable :: (t: *Test) {
    bench := open_bench(t);
    defer close(*bench);
    b := bench.b;
    ctx := bench.ctx;
    i32 := int_type(ctx, 32);
    ptr := ptr_type(ctx);
    fn := begin(bench, "apply", i32, .[ptr, i32]);
    build_ret(b, build_call(b, function_type(i32, .[i32]), function_param(fn, 0), .[function_param(fn, 1)]));

    // checked(x): x when x >= 0; the other branch is unreachable.
    checked := add_function(bench.m, "checked", function_type(i32, .[i32]));
    entry := append_block(ctx, checked, "entry");
    fine := append_block(ctx, checked, "fine");
    never := append_block(ctx, checked, "never");
    position_at_end(b, entry);
    build_cond_br(b, build_icmp(b, .SGE, function_param(checked, 0), const_int(i32, 0)), fine, never);
    position_at_end(b, fine);
    build_ret(b, function_param(checked, 0));
    position_at_end(b, never);
    build_unreachable(b);
    ir := copy_string(print_ir(checked),, temp);
    expect(find_index_from_left(ir, "\n  unreachable\n}") >= 0, ir);
    finish(t, *bench);

    apply := look_up(*bench, "apply", Apply);
    expect_equal(apply(cast(*void) builders_double, 21), 42);
    checked_fn := look_up(*bench, "checked", Un_I32);
    expect_equal(checked_fn(17), 17);
} @test
