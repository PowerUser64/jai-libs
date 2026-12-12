// Every expected number here comes from Jai arithmetic or a hand-worked sequence, not from an earlier run of Faust.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Process";
#import "String";
#import "Thread";
#import "Extensions/Testing";
#import "faust";
C :: #import "faust/c";

same :: (got: float32, want: float32, loc := #caller_location) {
    if got != want expect(false, tprint("got %, want %", got, want), loc);
}

// Deterministic input: a linear congruential generator, in [-1, 1).
noise :: (samples: [] float32, seed: u32 = 12345) {
    x := seed;
    for *samples {
        x = x * 1664525 + 1013904223;
        it.* = (cast(float32) (x >> 8) / 8388608.0) - 1.0;
    }
}

compile_or_fail :: (t: *Test, source: string, backend := Faust_Backend.LLVM, options: [] string = .[], sample_rate := 48000) -> Faust_Dsp {
    dsp, error := compile_dsp(source, sample_rate = sample_rate, options = options, backend = backend);
    expect_equal(error, "");
    return dsp;
}

// ---- Numbers ----------------------------------------------------------------------------------------------------------

sine_formula_matches_jai_math :: (t: *Test) {
    // Faust computes this in float32, and n * w loses precision as n grows, hence 1.0e-3 after 4800 samples.
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = sin(2 * ma.PI * 440 * ba.time / ma.SR);");
    defer close(*dsp);
    expect_equal(dsp.num_inputs, 0);
    expect_equal(dsp.num_outputs, 1);
    out: [4800] float32;
    expect(compute(*dsp, .[], .[out]));
    for out {
        want := sin(TAU64 * 440.0 * it_index / 48000.0);
        if !assert_that(abs(cast(float64) it - want), less_than(1.0e-3)) print("sample %: got %, want %\n", it_index, it, want);
    }
    // The first samples, where nothing has had time to accumulate.
    assert_that(abs(cast(float64) out[0]), less_than(1.0e-6));
    assert_that(abs(cast(float64) out[1] - 0.0575640269), less_than(1.0e-6));
    assert_that(abs(cast(float64) out[2] - 0.1149372), less_than(1.0e-6));
} @test

library_oscillator_matches_jai_math :: (t: *Test) {
    // os.osc is a 65536-entry table lookup: the error bound is the table's spacing times the slope, 2*pi/65536 at worst.
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = os.osc(440);");
    defer close(*dsp);
    out: [48000] float32;
    expect(compute(*dsp, .[], .[out]));
    for out {
        want := sin(TAU64 * 440.0 * it_index / 48000.0);
        if !assert_that(abs(cast(float64) it - want), less_than(2.0e-3)) print("sample %: got %, want %\n", it_index, it, want);
    }
    // Exactly 440 cycles in a second: count rising zero crossings.
    crossings := 0;
    for 1..out.count - 1 if out[it - 1] < 0 && out[it] >= 0 crossings += 1;
    expect(crossings == 439 || crossings == 440, tprint("% crossings", crossings));
} @test

gain_scales_known_input :: (t: *Test) {
    dsp := compile_or_fail(t, "process = *(0.25);");
    defer close(*dsp);
    input: [1000] float32;
    noise(input);
    out: [1000] float32;
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index] * 0.25);
} @test

parameter_changes_take_effect :: (t: *Test) {
    dsp := compile_or_fail(t, "gain = hslider(\"gain\", 1, 0, 2, 0.01); process = *(gain);");
    defer close(*dsp);
    input: [64] float32;
    noise(input);
    out: [64] float32;

    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index]);

    expect(set_param(*dsp, "gain", 0.5));
    v, found := get_param(*dsp, "gain");
    expect(found);
    same(v, 0.5);
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index] * 0.5);

    // Clamped to the declared maximum, or not when asked.
    expect(set_param(*dsp, "gain", 100));
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index] * 2);
    expect(set_param(*dsp, "gain", 3, clamp = false));
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index] * 3);

    reset_params(*dsp);
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index]);

    expect(!set_param(*dsp, "nothing", 1));
    _, missing := get_param(*dsp, "nothing");
    expect(!missing);
} @test

frequency_parameter_moves_the_sine :: (t: *Test) {
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = os.osc(hslider(\"freq\", 100, 1, 20000, 1));");
    defer close(*dsp);
    out: [48000] float32;
    crossings :: (samples: [] float32) -> int {
        n := 0;
        for 1..samples.count - 1 if samples[it - 1] < 0 && samples[it] >= 0 n += 1;
        return n;
    }
    expect(compute(*dsp, .[], .[out]));
    expect(abs(crossings(out) - 100) <= 1, tprint("% crossings at 100 Hz", crossings(out)));
    expect(set_param(*dsp, "freq", 1000));
    expect(compute(*dsp, .[], .[out]));
    expect(abs(crossings(out) - 1000) <= 1, tprint("% crossings at 1000 Hz", crossings(out)));
} @test

// Each of these is a call into the C library from compiled code, resolved when the program is linked by the JIT.
math_functions_run :: (t: *Test) {
    Case :: struct {
        faust: string;
        want: float64;
    }
    CASES :: Case.[
        .{ "abs", 0.5 }, .{ "acos", 1.04719755 }, .{ "asin", 0.52359878 }, .{ "atan", 0.46364761 }, .{ "atan2(_, 2)", 0.24497866 },
        .{ "ceil", 1 }, .{ "cos", 0.87758256 }, .{ "exp", 1.64872127 }, .{ "floor", 0 }, .{ "fmod(_, 0.3)", 0.2 },
        .{ "log", -0.69314718 }, .{ "log10", -0.30102999 }, .{ "pow(_, 3)", 0.125 }, .{ "remainder(_, 0.3)", -0.1 }, .{ "rint", 0 },
        .{ "round", 1 }, .{ "sin", 0.47942554 }, .{ "sqrt", 0.70710678 }, .{ "tan", 0.54630249 },
        .{ "ma.cosh", 1.12762597 }, .{ "ma.sinh", 0.52109531 }, .{ "ma.tanh", 0.46211716 }, .{ "ma.asinh", 0.48121183 },
        .{ "+(1) : ma.acosh", 0.96242365 }, .{ "ma.atanh", 0.54930614 }, .{ "ma.cbrt", 0.79370053 }, .{ "ma.hypot(_, 1)", 1.11803399 },
        .{ "ma.erf", 0.52049988 }, .{ "ma.erfc", 0.47950012 }, .{ "ma.gamma", 1.77245385 }, .{ "ma.lgamma", 0.57236494 },
        .{ "ma.copysign(_, -1)", -0.5 }, .{ "ma.ldexp(_, 3)", 4 },
    ];
    for CASES {
        dsp := compile_or_fail(t, tprint("import(\"stdfaust.lib\"); process = %;", it.faust));
        defer close(*dsp);
        input := float32.[0.5, 0.5];
        out: [2] float32;
        expect(compute(*dsp, .[input], .[out]));
        if !assert_that(abs(cast(float64) out[1] - it.want), less_than(1.0e-5)) print("%: got %, want %\n", it.faust, out[1], it.want);
    }
} @test

routing_sends_channels_where_declared :: (t: *Test) {
    dsp := compile_or_fail(t, "process(a, b, c) = c * 2, a + b, a - b, b;");
    defer close(*dsp);
    expect_equal(dsp.num_inputs, 3);
    expect_equal(dsp.num_outputs, 4);
    a, b, c: [256] float32;
    noise(a, 1);
    noise(b, 2);
    noise(c, 3);
    o0, o1, o2, o3: [256] float32;
    expect(compute(*dsp, .[a, b, c], .[o0, o1, o2, o3]));
    for 0..255 {
        same(o0[it], c[it] * 2);
        same(o1[it], a[it] + b[it]);
        same(o2[it], a[it] - b[it]);
        same(o3[it], b[it]);
    }
} @test

swapping_stereo_channels :: (t: *Test) {
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = ro.cross(2);");
    defer close(*dsp);
    l := float32.[1, 2, 3];
    r := float32.[-1, -2, -3];
    out_l, out_r: [3] float32;
    expect(compute(*dsp, .[l, r], .[out_l, out_r]));
    for 0..2 {
        same(out_l[it], r[it]);
        same(out_r[it], l[it]);
    }
} @test

wrong_buffers_are_refused :: (t: *Test) {
    dsp := compile_or_fail(t, "process = _, _;");
    defer close(*dsp);
    x, y, z: [8] float32;
    short: [4] float32;
    expect(!compute(*dsp, .[x], .[y, z]));
    expect(!compute(*dsp, .[x, y], .[z]));
    expect(!compute(*dsp, .[x, y], .[z, short]));
    expect(compute(*dsp, .[x, y], .[z, x]));
} @test

state_survives_blocks_and_clears :: (t: *Test) {
    // A running sum: y[n] = x[n] + y[n-1], worked by hand below.
    dsp := compile_or_fail(t, "process = + ~ _;");
    defer close(*dsp);
    input := float32.[1, 2, 3, 4];
    out: [4] float32;
    expect(compute(*dsp, .[input], .[out]));
    want1 := float32.[1, 3, 6, 10];
    for out same(it, want1[it_index]);
    expect(compute(*dsp, .[input], .[out]));
    want2 := float32.[11, 13, 16, 20];
    for out same(it, want2[it_index]);
    clear_state(*dsp);
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, want1[it_index]);
} @test

block_size_does_not_change_the_result :: (t: *Test) {
    source := "import(\"stdfaust.lib\"); process = fi.lowpass(2, 1000) : de.delay(100, 37);";
    whole := compile_or_fail(t, source);
    defer close(*whole);
    pieces := compile_or_fail(t, source);
    defer close(*pieces);
    input: [1024] float32;
    noise(input);
    a, b: [1024] float32;
    expect(compute(*whole, .[input], .[a]));
    done := 0;
    while done < 1024 {
        n := min(61, 1024 - done);
        in_view: [] float32 = .{ n, input.data + done };
        out_view: [] float32 = .{ n, b.data + done };
        expect(compute(*pieces, .[in_view], .[out_view]));
        done += n;
    }
    for a same(it, b[it_index]);
} @test

sample_rate_reaches_the_program :: (t: *Test) {
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = ma.SR;", sample_rate = 44100);
    defer close(*dsp);
    expect_equal(dsp.sample_rate, 44100);
    out: [2] float32;
    expect(compute(*dsp, .[], .[out]));
    same(out[0], 44100);
    init(*dsp, 96000);
    expect_equal(dsp.sample_rate, 96000);
    expect(compute(*dsp, .[], .[out]));
    same(out[0], 96000);
} @test

// ---- Errors -----------------------------------------------------------------------------------------------------------

invalid_source_is_an_error_value :: (t: *Test) {
    dsp, error := compile_dsp("process = nonexistent_symbol;");
    expect(error != "");
    expect(contains(error, "nonexistent_symbol"), tprint("message: %", error));
    expect(dsp.handle == null);
    close(*dsp); // harmless

    _, syntax := compile_dsp("process = = ;");
    expect(syntax != "");

    _, empty := compile_dsp("");
    expect(empty != "");

    // Well formed, but no program.
    _, no_process := compile_dsp("x = 1;");
    expect(contains(no_process, "process"), tprint("message: %", no_process));

    // Mismatched arities.
    _, arity := compile_dsp("process = (_, _) : (_, _, _);");
    expect(arity != "");

    // Missing import.
    _, import_error := compile_dsp("import(\"no_such_library.lib\"); process = _;");
    expect(contains(import_error, "no_such_library.lib"), tprint("message: %", import_error));

    // And the compiler is still in working order after all that.
    fine := compile_or_fail(t, "process = 1;");
    defer close(*fine);
    out: [1] float32;
    expect(compute(*fine, .[], .[out]));
    same(out[0], 1);
} @test

other_sample_formats_are_refused :: (t: *Test) {
    // Upstream would accept -double and then misread these float32 buffers.
    _, error := compile_dsp("process = _;", options = .["-double"]);
    expect(contains(error, "-double"), error);
} @test

interpreter_reports_errors_too :: (t: *Test) {
    dsp, error := compile_dsp("process = nonexistent_symbol;", backend = .INTERPRETER);
    defer close(*dsp);
    expect(contains(error, "nonexistent_symbol"), tprint("message: %", error));
    expect(dsp.handle == null);
} @test

// ---- User interface ---------------------------------------------------------------------------------------------------

UI_SOURCE :: #string END
    declare name "ui test";
    declare author "tests";
    f = vslider("h:top/v:inner/freq[unit:Hz][scale:log]", 440, 20, 8000, 2);
    g = hslider("h:top/gain", 0.5, 0, 1, 0.25);
    b = button("h:top/gate");
    c = checkbox("mute");
    n = nentry("steps", 3, 1, 16, 1);
    process = (f + g + b + c + n) : hbargraph("meter", 0, 10000) : vbargraph("second meter", -1, 1);
END;

ui_walk_has_labels_ranges_and_metadata :: (t: *Test) {
    check :: (t: *Test, backend: Faust_Backend) {
        dsp, error := compile_dsp(UI_SOURCE, name = "ui_test", backend = backend);
        expect_equal(error, "");
        defer close(*dsp);

        expect_equal(meta_value(dsp.metadata, "name"), "ui test");
        expect_equal(meta_value(dsp.metadata, "author"), "tests");
        expect_equal(dsp.params.count, 7);

        freq := find_param(*dsp, "freq");
        expect(freq != null);
        expect(freq.kind == .VERTICAL_SLIDER);
        expect_equal(freq.path, "/ui test/top/inner/freq");
        expect_equal(freq.label, "freq");
        same(freq.init, 440);
        same(freq.min, 20);
        same(freq.max, 8000);
        same(freq.step, 2);
        expect_equal(freq.depth, 3);
        expect_equal(meta_value(freq.metadata, "unit"), "Hz");
        expect_equal(meta_value(freq.metadata, "scale"), "log");
        expect_equal(meta_value(freq.metadata, "absent"), "");
        same(freq.zone.*, 440);

        gain := find_param(*dsp, "top/gain");
        expect(gain.kind == .HORIZONTAL_SLIDER);
        same(gain.step, 0.25);
        expect(find_param(*dsp, "gate").kind == .BUTTON);
        expect(find_param(*dsp, "mute").kind == .CHECK_BUTTON);
        steps := find_param(*dsp, "steps");
        expect(steps.kind == .NUM_ENTRY);
        same(steps.max, 16);
        meter := find_param(*dsp, "meter");
        expect(meter.kind == .HORIZONTAL_BARGRAPH);
        same(meter.max, 10000);
        expect(find_param(*dsp, "second meter").kind == .VERTICAL_BARGRAPH);

        // A path has to match whole components.
        expect(find_param(*dsp, "req") == null);

        // Groups open and close in order.
        opens, closes := 0, 0;
        for dsp.ui {
            if is_group(it) opens += 1;
            if it.kind == .CLOSE_BOX closes += 1;
        }
        expect_equal(opens, closes);
        expect(opens >= 3);

        // Meters are not for setting, and report what compute wrote: 440 + 0.5 + 0 + 0 + 3.
        expect(!set_param(*dsp, "meter", 1));
        out: [4] float32;
        expect(compute(*dsp, .[], .[out]));
        level, found := get_param(*dsp, "meter");
        expect(found);
        same(level, 443.5);
    }
    check(t, .LLVM);
    check(t, .INTERPRETER);
} @test

ambiguous_names_are_refused :: (t: *Test) {
    source := "process = hslider(\"h:a/gain\", 1, 0, 1, 0.1), hslider(\"h:b/gain\", 0.5, 0, 1, 0.1);";
    dsp := compile_or_fail(t, source);
    defer close(*dsp);
    expect(find_param(*dsp, "gain") == null);
    expect(!set_param(*dsp, "gain", 0));
    expect(set_param(*dsp, "a/gain", 0.2));
    expect(set_param(*dsp, "b/gain", 0.3));
    o1, o2: [1] float32;
    expect(compute(*dsp, .[], .[o1, o2]));
    same(o1[0], 0.2);
    same(o2[0], 0.3);
} @test

// ---- Factories --------------------------------------------------------------------------------------------------------

instances_of_one_factory_are_independent :: (t: *Test) {
    factory, error := compile_factory("process = + ~ _;");
    expect_equal(error, "");
    defer close(*factory);
    a, a_error := create_dsp(factory);
    expect_equal(a_error, "");
    defer close(*a);
    b, b_error := create_dsp(factory);
    expect_equal(b_error, "");
    defer close(*b);
    one := float32.[1];
    out: [1] float32;
    for 1..3 compute(*a, .[one], .[out]);
    same(out[0], 3);
    compute(*b, .[one], .[out]);
    same(out[0], 1);
    c, c_error := clone(*a);
    expect_equal(c_error, "");
    defer close(*c);
    compute(*c, .[one], .[out]);
    same(out[0], 1);
    compute(*a, .[one], .[out]);
    same(out[0], 4);
} @test

instances_work_at_any_optimization_level :: (t: *Test) {
    // Upstream's factory table keys on the level too, and an instance has to find its factory in that table.
    for level: 0..3 {
        dsp, error := compile_dsp("process = *(2);", opt_level = level);
        expect_equal(error, "");
        input := float32.[3];
        out: [1] float32;
        expect(compute(*dsp, .[input], .[out]));
        same(out[0], 6);
        close(*dsp);
    }
    target := faust_machine_target(,, temp);
    dsp, error := compile_dsp("process = *(2);", target = target);
    expect_equal(error, "");
    close(*dsp);
} @test

an_instance_outlives_its_factory_handle :: (t: *Test) {
    factory, error := compile_factory("process = *(3);");
    expect_equal(error, "");
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer close(*dsp);
    close(*factory);
    expect(factory.handle == null);
    input := float32.[2];
    out: [1] float32;
    expect(compute(*dsp, .[input], .[out]));
    same(out[0], 6);
} @test

the_same_program_shares_a_factory :: (t: *Test) {
    source := "process = *(7);";
    a, a_error := compile_factory(source);
    expect_equal(a_error, "");
    defer close(*a);
    b, b_error := compile_factory(source);
    expect_equal(b_error, "");
    defer close(*b);
    expect(a.handle == b.handle);
    key := sha_key(a,, temp);
    expect_equal(key.count, 40);

    found_any := false;
    for all_factory_keys(,, temp) if it == key found_any = true;
    expect(found_any);

    c, found := factory_from_sha_key(key);
    expect(found);
    expect(c.handle == a.handle);
    close(*c);
    // Other options, other factory.
    d, d_error := compile_factory(source, options = .["-vec"]);
    expect_equal(d_error, "");
    defer close(*d);
    expect(d.handle != a.handle);
    _, nothing := factory_from_sha_key("not a key");
    expect(!nothing);
} @test

factory_queries_answer :: (t: *Test) {
    factory, error := compile_factory("import(\"stdfaust.lib\"); process = os.osc(hslider(\"freq\", 440, 20, 8000, 1));", name = "query_me");
    expect_equal(error, "");
    defer close(*factory);
    expect_equal(factory_name(factory,, temp), "query_me");
    json := factory_json(factory,, temp);
    expect(contains(json, "\"name\": \"query_me\""), json);
    expect(contains(json, "\"freq\""));
    libraries := factory_libraries(factory,, temp);
    has_stdfaust := false;
    for libraries if contains(it, "stdfaust.lib") has_stdfaust = true;
    expect(has_stdfaust, tprint("%", libraries));
    expect(contains(factory_target(factory,, temp), ":"));
    expect(factory_dsp_code(factory,, temp) != "");
    expect(factory_compile_options(factory,, temp) != "");
} @test

// Runs both for 256 samples of the same input, expecting exactly the same output.
expect_same_output :: (t: *Test, a: Faust_Factory, b: Faust_Factory, tolerance: float32 = 0) {
    x, x_error := create_dsp(a);
    expect_equal(x_error, "");
    defer close(*x);
    y, y_error := create_dsp(b);
    expect_equal(y_error, "");
    defer close(*y);
    expect_equal(x.num_inputs, y.num_inputs);
    expect_equal(x.num_outputs, y.num_outputs);
    expect_equal(x.params.count, y.params.count);
    input: [256] float32;
    noise(input);
    out_x, out_y: [256] float32;
    expect(compute(*x, .[input], .[out_x]));
    expect(compute(*y, .[input], .[out_y]));
    for 0..255 if !assert_that(abs(out_x[it] - out_y[it]), at_most(tolerance)) print("sample %: % vs %\n", it, out_x[it], out_y[it]);
}

SAVED_SOURCE :: "import(\"stdfaust.lib\"); process = fi.lowpass(2, hslider(\"cut\", 1000, 20, 8000, 1));";

saved_factories_load_and_run_the_same :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE);
    expect_equal(error, "");
    defer close(*factory);

    // Each read makes a separate compile-side object, and a key that matches the original returns the original, so
    // compare outputs. A fresh process would not have the original in its table; see the file tests for that shape.
    bitcode := write_bitcode(factory,, temp);
    expect(bitcode != "");
    from_bitcode, bitcode_error := read_bitcode(bitcode);
    expect_equal(bitcode_error, "");
    defer close(*from_bitcode);
    expect_same_output(t, factory, from_bitcode);

    ir := write_ir(factory,, temp);
    expect(contains(ir, "define"));
    from_ir, ir_error := read_ir(ir);
    expect_equal(ir_error, "");
    defer close(*from_ir);
    expect_same_output(t, factory, from_ir);

    machine := write_machine_code(factory,, temp);
    expect(machine != "");
    from_machine, machine_error := read_machine_code(machine);
    expect_equal(machine_error, "");
    defer close(*from_machine);
    expect_same_output(t, factory, from_machine);

    _, bad := read_ir("this is not IR");
    expect(bad != "");
} @test

saved_factory_files_load_and_run_the_same :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE);
    expect_equal(error, "");
    defer close(*factory);
    for name: string.["test_saved.bc", "test_saved.ll", "test_saved.mc"] {
        defer file_delete(name);
        loaded: Faust_Factory;
        load_error: string;
        if name == {
            case "test_saved.bc";
                expect(save_bitcode(factory, name));
                loaded, load_error = load_bitcode(name);
            case "test_saved.ll";
                expect(save_ir(factory, name));
                loaded, load_error = load_ir(name);
            case "test_saved.mc";
                expect(save_machine_code(factory, name));
                loaded, load_error = load_machine_code(name);
        }
        expect_equal(load_error, "");
        defer close(*loaded);
        expect_same_output(t, factory, loaded);
    }
} @test

interpreter_bitcode_round_trip :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE, backend = .INTERPRETER);
    expect_equal(error, "");
    defer close(*factory);
    bitcode := write_bitcode(factory,, temp);
    expect(bitcode != "");
    loaded, load_error := read_bitcode(bitcode, backend = .INTERPRETER);
    expect_equal(load_error, "");
    defer close(*loaded);
    // The interpreter's bitcode is text, and writes constants to limited precision.
    expect_same_output(t, factory, loaded, tolerance = 1.0e-4);
} @test

// ---- Backends agree ---------------------------------------------------------------------------------------------------

interpreter_matches_llvm :: (t: *Test) {
    source := "import(\"stdfaust.lib\"); process = _ * 0.5 + os.osc(hslider(\"f\", 220, 20, 8000, 1)) * 0.25 : fi.lowpass(1, 3000);";
    a := compile_or_fail(t, source, .LLVM);
    defer close(*a);
    b := compile_or_fail(t, source, .INTERPRETER);
    defer close(*b);
    input: [2048] float32;
    noise(input);
    out_a, out_b: [2048] float32;
    expect(compute(*a, .[input], .[out_a]));
    expect(compute(*b, .[input], .[out_b]));
    // Two compilers: the same order of operations but not always the same rounding.
    for out_a { if !assert_that(abs(it - out_b[it_index]), less_than(1.0e-5)) print("sample %: % vs %\n", it_index, it, out_b[it_index]); }
    assert_that(abs(out_a[1000]), greater_than(0));
} @test

// ---- Standard library -------------------------------------------------------------------------------------------------

every_embedded_library_is_importable :: (t: *Test) {
    names := faust_embedded_libraries(,, temp);
    expect(names.count >= 40, tprint("only % libraries", names.count));
    has :: (names: [] string, name: string) -> bool {
        for names if it == name return true;
        return false;
    }
    expect(has(names, "stdfaust.lib"));
    expect(has(names, "oscillators.lib"));
    expect(has(names, "filters.lib"));
    expect(contains(faust_embedded_library("stdfaust.lib"), "library(\"oscillators.lib\")"));
    expect_equal(faust_embedded_library("no_such.lib"), "");

    for names {
        if !ends_with(it, ".lib") || contains(it, "/") continue;
        // Fails the same way against the files on disk: upstream's doc.lib clashes with a local definition in basics.lib.
        if it == "doc.lib" continue;
        source := tprint("import(\"%\"); process = _;", it);
        factory, error := compile_factory(source, backend = .INTERPRETER);
        expect_equal(error, "");
        close(*factory);
    }
} @test

the_dx7_preset_file_is_left_out :: (t: *Test) {
    names := faust_embedded_libraries(,, temp);
    expect_equal(names.count, 50);
    for names {
        expect(!contains(it, "dx7presets"), it);
        expect(!contains(faust_embedded_library(it), "dx7_BRASS1(freq"), it);
    }
    expect_equal(faust_embedded_library("dx7presets/dx7_brass.syx.lib"), "");
    expect_equal(faust_embedded_library("dx7_brass.syx.lib"), "");
} @test

a_library_in_a_subfolder_finds_its_neighbours :: (t: *Test) {
    // stdfaust.lib's `dx` is dx7/dx7.lib, whose operator.lib imports pitchenv.lib by bare name.
    factory, error := compile_factory("import(\"stdfaust.lib\"); process = dx.fdbkscalef(0);", backend = .INTERPRETER);
    expect_equal(error, "");
    close(*factory);
} @test

a_local_library_wins_over_an_embedded_one :: (t: *Test) {
    name := "test_local_faust_dir";
    make_directory_if_it_does_not_exist(name);
    defer delete_directory(name);
    path := tprint("%/mylib.lib", name);
    expect(write_entire_file(path, "answer = 42;\n"));
    defer file_delete(path);
    dsp, error := compile_dsp("import(\"mylib.lib\"); process = answer;", options = .["-I", name]);
    expect_equal(error, "");
    defer close(*dsp);
    out: [1] float32;
    expect(compute(*dsp, .[], .[out]));
    same(out[0], 42);
} @test

files_compile_too :: (t: *Test) {
    path := "test_from_file.dsp";
    expect(write_entire_file(path, "import(\"stdfaust.lib\");\nprocess = _ * 2;\n"));
    defer file_delete(path);
    factory, error := compile_factory_from_file(path);
    expect_equal(error, "");
    defer close(*factory);
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer close(*dsp);
    input := float32.[4];
    out: [1] float32;
    expect(compute(*dsp, .[input], .[out]));
    same(out[0], 8);
} @test

// ---- Tools ------------------------------------------------------------------------------------------------------------

version_and_target :: (t: *Test) {
    expect(begins_with(faust_version(), "2.95.5"), faust_version());
    expect(contains(faust_version(), "23.1.3"), faust_version());
    expect(contains(faust_machine_target(,, temp), ":"));
    expect_equal(FAUST_VERSION, "2.95.5");
} @test

sha1_matches_the_published_vector :: (t: *Test) {
    push_allocator(temp);
    expect_equal(to_upper_copy(faust_sha1("abc")), "A9993E364706816ABA3E25717850C26C9CD0D89D");
} @test

expanding_inlines_the_libraries :: (t: *Test) {
    expanded, key, error := faust_expand_source("import(\"stdfaust.lib\"); process = os.osc(440);",, temp);
    expect_equal(error, "");
    expect(contains(expanded, "process"));
    expect(key != "");
    expect(!contains(expanded, "import("));
    _, _, bad := faust_expand_source("process = oops;");
    expect(bad != "");
} @test

translating_to_c :: (t: *Test) {
    code, error := faust_translate("process = *(0.5);", "c", name = "half",, temp);
    expect_equal(error, "");
    expect(contains(code, "computehalf") || contains(code, "compute"), code);
    _, bad := faust_translate("process = oops;", "c");
    expect(bad != "");
} @test

// ---- Signals and boxes ------------------------------------------------------------------------------------------------

a_program_built_from_signals :: (t: *Test) {
    faust_lib_context();
    // out = in * 0.5 + 1
    out := C.CsigAdd(C.CsigMul(C.CsigInput(0), C.CsigReal(0.5)), C.CsigInt(1));
    factory, error := compile_factory_from_signals("from_signals", .[out]);
    expect_equal(error, "");
    defer close(*factory);

    // A nested compile from text would destroy `out`'s state, so it is refused.
    _, refused := compile_factory("process = _;");
    expect(refused != "");

    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer close(*dsp);
    input := float32.[0, 1, 2, -2];
    want := float32.[1, 1.5, 2, 0];
    output: [4] float32;
    expect(compute(*dsp, .[input], .[output]));
    for output same(it, want[it_index]);
} @test

a_program_built_from_boxes :: (t: *Test) {
    faust_lib_context();
    // process = _ * 3
    box := C.CboxSeq(C.CboxPar(C.CboxWire(), C.CboxReal(3)), C.CboxMul());
    factory, error := compile_factory_from_box("from_boxes", box);
    expect_equal(error, "");
    defer close(*factory);
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer close(*dsp);
    input := float32.[1, -2];
    output: [2] float32;
    expect(compute(*dsp, .[input], .[output]));
    same(output[0], 3);
    same(output[1], -6);
} @test

// ---- Threads ----------------------------------------------------------------------------------------------------------

Thread_Job :: struct {
    index: int;
    failures: int;
}

compile_on_a_thread :: (thread: *Thread) -> s64 {
    job := cast(*Thread_Job) thread.data;
    // Different programs, so they really do compile, repeatedly and at the same time.
    for round: 0..3 {
        gain := job.index * 10 + round + 1;
        source := tprint("import(\"stdfaust.lib\"); process = *(%) : +(os.osc(0) * 0);", gain);
        dsp, error := compile_dsp(source);
        if error {
            job.failures += 1;
            continue;
        }
        input: [32] float32;
        output: [32] float32;
        for *input it.* = cast(float32) it_index;
        compute(*dsp, .[input], .[output]);
        for output if it != input[it_index] * gain job.failures += 1;
        close(*dsp);
        reset_temporary_storage();
    }
    return 0;
}

compiling_on_several_threads_at_once :: (t: *Test) {
    jobs: [4] Thread_Job;
    threads: [4] Thread;
    for *threads {
        jobs[it_index].index = it_index;
        thread_init(it, compile_on_a_thread);
        it.data = *jobs[it_index];
        thread_start(it);
    }
    for *threads {
        while !thread_is_done(it) sleep_milliseconds(1);
        thread_deinit(it);
    }
    for jobs expect_equal(it.failures, 0);
} @test

Audio_Job :: struct {
    dsp: *Faust_Dsp;
    blocks: int;
    done: bool;
    failures: int;
}

audio_on_a_thread :: (thread: *Thread) -> s64 {
    job := cast(*Audio_Job) thread.data;
    input: [64] float32;
    output: [64] float32;
    for *input it.* = cast(float32) it_index;
    while !job.done {
        compute(job.dsp, .[input], .[output]);
        for output if it != input[it_index] * 2 job.failures += 1;
        job.blocks += 1;
    }
    return 0;
}

audio_runs_while_another_thread_compiles :: (t: *Test) {
    dsp := compile_or_fail(t, "process = *(2);");
    defer close(*dsp);
    job: Audio_Job;
    job.dsp = *dsp;
    thread: Thread;
    thread_init(*thread, audio_on_a_thread);
    thread.data = *job;
    thread_start(*thread);

    for 1..6 {
        other, error := compile_dsp(tprint("import(\"stdfaust.lib\"); process = fi.lowpass(%, 1000);", it));
        expect_equal(error, "");
        close(*other);
    }
    job.done = true;
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    expect(job.blocks > 0);
    expect_equal(job.failures, 0);
} @test

// ---- Cleanup and zero values ------------------------------------------------------------------------------------------

close_is_safe_twice_and_on_a_zero_value :: (t: *Test) {
    dsp := compile_or_fail(t, "process = *(2);");
    close(*dsp);
    expect(dsp.handle == null);
    expect(dsp.ui.data == null);
    close(*dsp);

    factory, error := compile_factory("process = *(2);");
    expect_equal(error, "");
    close(*factory);
    expect(factory.handle == null);
    close(*factory);

    zero_dsp: Faust_Dsp;
    close(*zero_dsp);
    zero_factory: Faust_Factory;
    close(*zero_factory);
} @test

close_frees_under_the_allocator_that_made_the_instance :: (t: *Test) {
    counts: Counts;
    a := Allocator.{ counting, *counts };
    dsp, error := compile_dsp(UI_SOURCE,, a);
    expect_equal(error, "");
    expect(counts.allocations > 0);
    close(*dsp); // Under the test's allocator, whose leak check would see any of it.
    expect_equal(counts.frees, counts.allocations);
} @test

caught_assertion: string;

catch_assertion :: (loc: Source_Code_Location, message: string) -> bool {
    caught_assertion = message;
    return false;
}

expect_assertion :: (text: string, body: Code, loc := #caller_location) #expand {
    caught_assertion = "";
    catching := context;
    catching.assertion_failed = catch_assertion;
    push_context catching {
        #insert body;
    }
    expect(contains(caught_assertion, text), tprint("wanted an assertion with \"%\", got \"%\"", text, caught_assertion), loc);
}

a_zero_factory_fails_clearly :: (t: *Test) {
    zero: Faust_Factory;
    NOT_OPEN :: "this Faust_Factory isn't open";

    expect_assertion(NOT_OPEN, #code {
        expect_equal(sha_key(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_name(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_json(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_libraries(zero).count, 0);
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_warnings(zero).count, 0);
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_compile_options(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_target(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(factory_dsp_code(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(write_bitcode(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(write_ir(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(write_machine_code(zero), "");
    });
    expect_assertion(NOT_OPEN, #code {
        expect(!save_ir(zero, "unused.ll"));
    });
    expect_assertion(NOT_OPEN, #code {
        expect(!save_machine_code(zero, "unused.mc"));
    });

    expect(!save_bitcode(zero, "unused.bc"));
    expect(!file_exists("unused.bc"));
    expect(retain(zero).handle == null);
    dsp, error := create_dsp(zero);
    defer close(*dsp);
    expect(dsp.handle == null);
    expect(contains(error, NOT_OPEN), error);
} @test

a_zero_dsp_fails_clearly :: (t: *Test) {
    zero: Faust_Dsp;
    NOT_OPEN :: "this Faust_Dsp isn't open";

    expect(!compute(*zero, .[], .[]));
    expect_assertion(NOT_OPEN, #code {
        compute(*zero, 16, null, null);
    });
    expect_assertion(NOT_OPEN, #code {
        expect_equal(render(*zero, 16).count, 0);
    });
    expect_assertion(NOT_OPEN, #code {
        init(*zero, 48000);
    });
    expect_assertion(NOT_OPEN, #code {
        clear_state(*zero);
    });
    expect_assertion(NOT_OPEN, #code {
        reset_params(*zero);
    });
    expect_equal(zero.sample_rate, 0);

    _, clone_error := clone(*zero);
    expect(contains(clone_error, NOT_OPEN), clone_error);
    expect(find_param(*zero, "x") == null);
    expect(!set_param(*zero, "x", 1));
    _, found := get_param(*zero, "x");
    expect(!found);

    // A closed one is a zero one.
    dsp := compile_or_fail(t, "process = 1;");
    close(*dsp);
    out: [1] float32;
    expect(!compute(*dsp, .[], .[out]));
    same(out[0], 0);
} @test

items_without_a_value_fail_clearly :: (t: *Test) {
    dsp := compile_or_fail(t, UI_SOURCE);
    defer close(*dsp);
    missing := find_param(*dsp, "no such control");
    expect(missing == null);
    expect_assertion("isn't a control", #code {
        set_param(missing, 1);
    });
    expect_assertion("has no value", #code {
        same(get_param(missing), 0);
    });

    group := *dsp.ui[0];
    expect(is_group(group.*));
    expect_assertion("isn't a control", #code {
        set_param(group, 1);
    });
    expect_assertion("has no value", #code {
        same(get_param(group), 0);
    });

    meter := find_param(*dsp, "meter");
    expect_assertion("isn't a control", #code {
        set_param(meter, 1);
    });
} @test

llvm_only_calls_say_so_on_an_interpreter_factory :: (t: *Test) {
    factory, error := compile_factory("process = _;", backend = .INTERPRETER);
    expect_equal(error, "");
    defer close(*factory);
    expect_assertion("needs the LLVM backend", #code {
        expect_equal(write_ir(factory), "");
    });
    expect_assertion("needs the LLVM backend", #code {
        expect(!save_ir(factory, "unused.ll"));
    });
    expect_assertion("needs the LLVM backend", #code {
        expect_equal(write_machine_code(factory), "");
    });
    expect_assertion("needs the LLVM backend", #code {
        expect(!save_machine_code(factory, "unused.mc"));
    });
} @test

a_bad_sample_rate_is_refused :: (t: *Test) {
    dsp, error := compile_dsp("process = _;", sample_rate = 0);
    defer close(*dsp);
    expect(dsp.handle == null);
    expect(contains(error, "isn't a sample rate"), error);

    fine := compile_or_fail(t, "process = _;", sample_rate = 44100);
    defer close(*fine);
    expect_assertion("isn't a sample rate", #code {
        init(*fine, -1);
    });
    expect_equal(fine.sample_rate, 44100);
} @test

// ---- Errors that name their cause -------------------------------------------------------------------------------------

a_missing_file_is_named :: (t: *Test) {
    for backend: Faust_Backend.[.LLVM, .INTERPRETER] {
        factory, error := compile_factory_from_file("/no/such/program.dsp", backend = backend);
        defer close(*factory);
        expect(factory.handle == null);
        expect(contains(error, "/no/such/program.dsp"), error);
    }
} @test

// ---- Saving ------------------------------------------------------------------------------------------------------------

// Without the original in upstream's table, as in a later run of the program.
saved_files_load_after_the_original_is_gone :: (t: *Test) {
    for name: string.["test_gone.bc", "test_gone.ll", "test_gone.mc"] {
        // A program of its own for each, so nothing else holds it in the table.
        factory, error := compile_factory(tprint("process = *(%);", it_index + 11));
        expect_equal(error, "");
        defer file_delete(name);
        loaded: Faust_Factory;
        load_error: string;
        if name == {
            case "test_gone.bc";
                expect(save_bitcode(factory, name));
                close(*factory);
                loaded, load_error = load_bitcode(name);
            case "test_gone.ll";
                expect(save_ir(factory, name));
                close(*factory);
                loaded, load_error = load_ir(name);
            case "test_gone.mc";
                expect(save_machine_code(factory, name));
                close(*factory);
                loaded, load_error = load_machine_code(name);
        }
        expect_equal(load_error, "");
        defer close(*loaded);
        dsp, dsp_error := create_dsp(loaded);
        expect_equal(dsp_error, "");
        defer close(*dsp);
        input := float32.[2];
        out: [1] float32;
        expect(compute(*dsp, .[input], .[out]));
        same(out[0], cast(float32) (2 * (it_index + 11)));
    }
} @test

interpreter_bitcode_files_round_trip :: (t: *Test) {
    factory, error := compile_factory("process = *(21);", backend = .INTERPRETER);
    expect_equal(error, "");
    path := "test_interpreter.fbc";
    defer file_delete(path);
    expect(save_bitcode(factory, path));
    close(*factory);
    loaded, load_error := load_bitcode(path, backend = .INTERPRETER);
    expect_equal(load_error, "");
    defer close(*loaded);
    dsp, dsp_error := create_dsp(loaded);
    expect_equal(dsp_error, "");
    defer close(*dsp);
    input := float32.[2];
    out: [1] float32;
    expect(compute(*dsp, .[input], .[out]));
    same(out[0], 42);

    // Upstream only reads this extension, and says so.
    _, wrong_extension := load_bitcode("test_interpreter.bc", backend = .INTERPRETER);
    expect(contains(wrong_extension, ".fbc"), wrong_extension);
} @test

// ---- Who owns what ----------------------------------------------------------------------------------------------------

Counts :: struct {
    allocations: int;
    frees: int;
}

counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old: *void, data: *void) -> *void {
    counts := cast(*Counts) data;
    if mode == .ALLOCATE || (mode == .RESIZE && !old) counts.allocations += 1;
    if mode == .FREE && old counts.frees += 1;
    return context.default_allocator.proc(mode, size, old_size, old, context.default_allocator.data);
}

returned_data_comes_from_the_context_allocator :: (t: *Test) {
    factory, error := compile_factory("import(\"stdfaust.lib\"); process = os.osc(440);", name = "owned");
    expect_equal(error, "");
    defer close(*factory);

    counts: Counts;
    a := Allocator.{ counting, *counts };
    push_allocator(a);

    // Each is one block from `a`, freed the way its comment says.
    expect_one_string :: (text: string, counts: *Counts, loc := #caller_location) #expand {
        expect(text != "", "empty", loc);
        expect_equal(counts.allocations, counts.frees + 1, loc = loc);
        free(text);
        expect_equal(counts.allocations, counts.frees, loc = loc);
    }
    expect_one_string(sha_key(factory), *counts);
    expect_one_string(factory_name(factory), *counts);
    expect_one_string(factory_json(factory), *counts);
    expect_one_string(factory_compile_options(factory), *counts);
    expect_one_string(factory_target(factory), *counts);
    expect_one_string(factory_dsp_code(factory), *counts);
    expect_one_string(write_bitcode(factory), *counts);
    expect_one_string(write_ir(factory), *counts);
    expect_one_string(write_machine_code(factory), *counts);
    expect_one_string(faust_machine_target(), *counts);
    expect_one_string(faust_sha1("abc"), *counts);

    code, code_error := faust_translate("process = _;", "c");
    expect_equal(code_error, "");
    expect_one_string(code, *counts);

    expanded, key, expand_error := faust_expand_source("process = _;");
    expect_equal(expand_error, "");
    expect_equal(counts.allocations, counts.frees + 2);
    free(expanded);
    free(key);
    expect_equal(counts.allocations, counts.frees);

    // Lists are one block with their text, and don't depend on temporary storage.
    libraries := factory_libraries(factory);
    expect(libraries.count > 0);
    copy := copy_string(libraries[0],, temp);
    expect_equal(counts.allocations, counts.frees + 1);
    expect(libraries[0] == copy);
    array_free(libraries);
    expect_equal(counts.allocations, counts.frees);

    keys := all_factory_keys();
    expect(keys.count > 0);
    expect_equal(counts.allocations, counts.frees + 1);
    array_free(keys);
    expect_equal(counts.allocations, counts.frees);

    names := faust_embedded_libraries();
    expect(names.count > 0);
    expect_equal(counts.allocations, counts.frees + 1);
    reset_temporary_storage();
    expect(array_find(names, "stdfaust.lib"));
    array_free(names);
    expect_equal(counts.allocations, counts.frees);
} @test

// ---- Library context and the global lock ------------------------------------------------------------------------------

Lock_Job :: struct {
    finished: bool;
    failures: int;
}

compile_when_the_lock_is_free :: (thread: *Thread) -> s64 {
    job := cast(*Lock_Job) thread.data;
    dsp, error := compile_dsp("process = *(31);");
    if error job.failures += 1;
    close(*dsp);
    reset_temporary_storage();
    job.finished = true;
    return 0;
}

lib_context_holds_the_global_lock_for_its_scope :: (t: *Test) {
    job: Lock_Job;
    thread: Thread;
    thread_init(*thread, compile_when_the_lock_is_free);
    thread.data = *job;
    {
        faust_lib_context();
        input := C.CsigInput(0);
        thread_start(*thread);
        sleep_milliseconds(100);
        expect(!job.finished, "another thread compiled inside the scope");

        // And what this scope had built is still there to use.
        factory, error := compile_factory_from_signals("held", .[C.CsigMul(input, C.CsigReal(0.5))]);
        expect_equal(error, "");
        close(*factory);
        expect(!job.finished, "another thread compiled inside the scope");
    }
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    expect(job.finished);
    expect_equal(job.failures, 0);
} @test

lib_context_ends_when_its_block_returns :: (t: *Test) {
    leave_early :: () -> bool {
        faust_lib_context();
        _, refused := compile_factory("process = _;");
        return refused != "";
    }
    expect(leave_early());
    // Both the flag and the lock have gone: this thread compiles, and so does another.
    fine := compile_or_fail(t, "process = *(5);");
    close(*fine);

    job: Lock_Job;
    thread: Thread;
    thread_init(*thread, compile_when_the_lock_is_free);
    thread.data = *job;
    thread_start(*thread);
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    expect_equal(job.failures, 0);
} @test

lib_contexts_do_not_nest :: (t: *Test) {
    faust_lib_context();
    input := C.CsigInput(0);
    expect_assertion("already open", #code {
        faust_lib_context();
    });
    // The first scope is intact.
    factory, error := compile_factory_from_signals("still_open", .[input]);
    expect_equal(error, "");
    close(*factory);
} @test

building_outside_a_lib_context_is_an_error :: (t: *Test) {
    from_signals, signals_error := compile_factory_from_signals("nope", .[]);
    defer close(*from_signals);
    expect(from_signals.handle == null);
    expect(contains(signals_error, "faust_lib_context"), signals_error);
    from_box, box_error := compile_factory_from_box("nope", null);
    defer close(*from_box);
    expect(from_box.handle == null);
    expect(contains(box_error, "faust_lib_context"), box_error);
} @test

null_programs_are_an_error :: (t: *Test) {
    faust_lib_context();
    _, no_signals := compile_factory_from_signals("nope", .[]);
    expect(contains(no_signals, "at least one"), no_signals);
    _, null_signal := compile_factory_from_signals("nope", .[C.CsigInput(0), null]);
    expect(contains(null_signal, "signal 1 is null"), null_signal);
    _, null_box := compile_factory_from_box("nope", null);
    expect(contains(null_box, "null"), null_box);
} @test

// ---- What a plain import gives, and compile-time use -------------------------------------------------------------------

// Asks jaic about a small program using this copy of the module: -check, so nothing is linked. `dir` is a copy of
// temp_dir(t), taken first thing in the test: on 0.44.0 that string is in temporary storage, and the next tprint overwrites it.
jaic_check :: (dir: string, source: string, import_dir := "") -> launched: bool, passed: bool, output: string {
    push_allocator(temp);
    path := tprint("%/check_me.jai", dir);
    expect(write_entire_file(path, source), path);
    folder := ifx import_dir then import_dir else tprint("%../..", #filepath);
    result, output, errors, _ := run_command("jaic", path, "-import_dir", folder, "-check", capture_and_return_output = true);
    if result.type == .FAILED_TO_LAUNCH return false, false, "";
    return true, result.type == .EXITED && result.exit_code == 0, tprint("%\n%", output, errors);
}

compile_time_use_says_why_it_cannot_work :: (t: *Test) {
    dir := copy_string(temp_dir(t));
    defer free(dir);
    PROGRAM :: "#import \"Basic\";\n#import \"faust\";\n%\nmain :: () {}\n";

    launched, passed, output := jaic_check(dir, tprint(PROGRAM, "main_time :: () { print(\"%\", faust_version()); }"));
    if !launched skip(t, "jaic isn't on PATH");
    expect(passed, output); // The same call is fine at run time, so what's below is about `#run`.

    for string.["#run faust_version();", "#run compile_dsp(\"process = _;\");", "#run { faust_lib_context(); }"] {
        _, refused, message := jaic_check(dir, tprint(PROGRAM, it));
        expect(!refused, it);
        expect(contains(message, "libfaust can't run at compile time"), message);
    }
} @test

plain_imports_leave_the_generic_names_alone :: (t: *Test) {
    dir := copy_string(temp_dir(t));
    defer free(dir);
    launched, passed, output := jaic_check(dir, "#import \"faust\";\n#assert !#exists(C) && !#exists(version);\nmain :: () {}\n");
    if !launched skip(t, "jaic isn't on PATH");
    expect(passed, output);

    _, raw_compiled, _ := jaic_check(dir, "#import \"faust\";\nmain :: () { x := C.FAUSTVERSION; }\n");
    expect(!raw_compiled, "C reached through a plain import");

    _, reached, reach_output := jaic_check(dir, "#import \"faust\";\nC :: #import \"faust/c\";\nmain :: () { faust_lib_context(); s := C.CsigInput(0); compile_factory_from_signals(\"x\", .[s]); }\n");
    expect(reached, reach_output);
} @test

a_missing_archive_says_what_to_run :: (t: *Test) {
    dir := copy_string(temp_dir(t));
    defer free(dir);
    push_allocator(temp);

    copy := tprint("%/no_archive/faust", dir);
    make_directory_if_it_does_not_exist(tprint("%/c", copy), recursive = true);
    expect(copy_file(tprint("%../module.jai", #filepath), tprint("%/module.jai", copy)));
    expect(copy_file(tprint("%../target.jai", #filepath), tprint("%/target.jai", copy)));
    expect(copy_file(tprint("%../raw.jai", #filepath), tprint("%/raw.jai", copy)));
    expect(copy_file(tprint("%../c/module.jai", #filepath), tprint("%/c/module.jai", copy)));
    expect(copy_file(tprint("%../c/link.jai", #filepath), tprint("%/c/link.jai", copy)));

    launched, passed, output := jaic_check(dir, "#import \"faust\";\nmain :: () {}\n", tprint("%/no_archive", dir));
    if !launched skip(t, "jaic isn't on PATH");
    expect(!passed);
    expect(contains(output, "the archive for this platform isn't here"), output);
    expect(contains(output, "tools/fetch.jai"), output);
} @test
