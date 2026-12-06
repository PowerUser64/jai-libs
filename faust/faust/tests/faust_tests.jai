// Every expected number here comes from Jai arithmetic or a hand-worked sequence, not from an earlier run of Faust.
#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "Thread";
#import "Extensions/Testing";
#import "faust";

same :: (got: float32, want: float32, loc := #caller_location) {
    if got != want expect(false, tprint("got %, want %", got, want), loc);
}

// Deterministic input: a linear congruential generator, in [-1, 1).
noise :: (samples: [] float32, seed: u32 = 12345) {
    x := seed;
    for * samples {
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
    defer destroy(*dsp);
    expect_equal(dsp.num_inputs, 0);
    expect_equal(dsp.num_outputs, 1);
    out: [4800] float32;
    expect(compute(*dsp, .[], .[out]));
    for out {
        want := sin(TAU64 * 440.0 * it_index / 48000.0);
        expect(abs(cast(float64) it - want) < 1.0e-3, tprint("sample %: got %, want %", it_index, it, want));
    }
    // The first samples, where nothing has had time to accumulate.
    expect(abs(cast(float64) out[0]) < 1.0e-6);
    expect(abs(cast(float64) out[1] - 0.0575640269) < 1.0e-6);
    expect(abs(cast(float64) out[2] - 0.1149372) < 1.0e-6);
} @test

library_oscillator_matches_jai_math :: (t: *Test) {
    // os.osc is a 65536-entry table lookup: the error bound is the table's spacing times the slope, 2*pi/65536 at worst.
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = os.osc(440);");
    defer destroy(*dsp);
    out: [48000] float32;
    expect(compute(*dsp, .[], .[out]));
    for out {
        want := sin(TAU64 * 440.0 * it_index / 48000.0);
        expect(abs(cast(float64) it - want) < 2.0e-3, tprint("sample %: got %, want %", it_index, it, want));
    }
    // Exactly 440 cycles in a second: count rising zero crossings.
    crossings := 0;
    for 1..out.count - 1 if out[it - 1] < 0 && out[it] >= 0 crossings += 1;
    expect(crossings == 439 || crossings == 440, tprint("% crossings", crossings));
} @test

gain_scales_known_input :: (t: *Test) {
    dsp := compile_or_fail(t, "process = *(0.25);");
    defer destroy(*dsp);
    input: [1000] float32;
    noise(input);
    out: [1000] float32;
    expect(compute(*dsp, .[input], .[out]));
    for out same(it, input[it_index] * 0.25);
} @test

parameter_changes_take_effect :: (t: *Test) {
    dsp := compile_or_fail(t, "gain = hslider(\"gain\", 1, 0, 2, 0.01); process = *(gain);");
    defer destroy(*dsp);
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
    defer destroy(*dsp);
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
    Case :: struct { faust: string; want: float64; }
    CASES :: Case.[
        .{"abs", 0.5}, .{"acos", 1.04719755}, .{"asin", 0.52359878}, .{"atan", 0.46364761}, .{"atan2(_, 2)", 0.24497866},
        .{"ceil", 1}, .{"cos", 0.87758256}, .{"exp", 1.64872127}, .{"floor", 0}, .{"fmod(_, 0.3)", 0.2},
        .{"log", -0.69314718}, .{"log10", -0.30102999}, .{"pow(_, 3)", 0.125}, .{"remainder(_, 0.3)", -0.1}, .{"rint", 0},
        .{"round", 1}, .{"sin", 0.47942554}, .{"sqrt", 0.70710678}, .{"tan", 0.54630249},
        .{"ma.cosh", 1.12762597}, .{"ma.sinh", 0.52109531}, .{"ma.tanh", 0.46211716}, .{"ma.asinh", 0.48121183},
        .{"+(1) : ma.acosh", 0.96242365}, .{"ma.atanh", 0.54930614}, .{"ma.cbrt", 0.79370053}, .{"ma.hypot(_, 1)", 1.11803399},
        .{"ma.erf", 0.52049988}, .{"ma.erfc", 0.47950012}, .{"ma.gamma", 1.77245385}, .{"ma.lgamma", 0.57236494},
        .{"ma.copysign(_, -1)", -0.5}, .{"ma.ldexp(_, 3)", 4},
    ];
    for CASES {
        dsp := compile_or_fail(t, tprint("import(\"stdfaust.lib\"); process = %;", it.faust));
        defer destroy(*dsp);
        input := float32.[0.5, 0.5];
        out: [2] float32;
        expect(compute(*dsp, .[input], .[out]));
        expect(abs(cast(float64) out[1] - it.want) < 1.0e-5, tprint("%: got %, want %", it.faust, out[1], it.want));
    }
} @test

routing_sends_channels_where_declared :: (t: *Test) {
    dsp := compile_or_fail(t, "process(a, b, c) = c * 2, a + b, a - b, b;");
    defer destroy(*dsp);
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
    defer destroy(*dsp);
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
    dsp := compile_or_fail(t, "process = _, _;" );
    defer destroy(*dsp);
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
    defer destroy(*dsp);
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
    defer destroy(*whole);
    pieces := compile_or_fail(t, source);
    defer destroy(*pieces);
    input: [1024] float32;
    noise(input);
    a, b: [1024] float32;
    expect(compute(*whole, .[input], .[a]));
    done := 0;
    while done < 1024 {
        n := min(61, 1024 - done);
        in_view: [] float32 = .{n, input.data + done};
        out_view: [] float32 = .{n, b.data + done};
        expect(compute(*pieces, .[in_view], .[out_view]));
        done += n;
    }
    for a same(it, b[it_index]);
} @test

sample_rate_reaches_the_program :: (t: *Test) {
    dsp := compile_or_fail(t, "import(\"stdfaust.lib\"); process = ma.SR;", sample_rate = 44100);
    defer destroy(*dsp);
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
    destroy(*dsp); // harmless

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
    defer destroy(*fine);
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
        defer destroy(*dsp);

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
    defer destroy(*dsp);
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
    defer destroy(*factory);
    a, a_error := create_dsp(factory);
    expect_equal(a_error, "");
    defer destroy(*a);
    b, b_error := create_dsp(factory);
    expect_equal(b_error, "");
    defer destroy(*b);
    one := float32.[1];
    out: [1] float32;
    for 1..3 compute(*a, .[one], .[out]);
    same(out[0], 3);
    compute(*b, .[one], .[out]);
    same(out[0], 1);
    c, c_error := clone(*a);
    expect_equal(c_error, "");
    defer destroy(*c);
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
        destroy(*dsp);
    }
    target := machine_target();
    dsp, error := compile_dsp("process = *(2);", target = target);
    expect_equal(error, "");
    destroy(*dsp);
} @test

an_instance_outlives_its_factory_handle :: (t: *Test) {
    factory, error := compile_factory("process = *(3);");
    expect_equal(error, "");
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer destroy(*dsp);
    destroy(*factory);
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
    defer destroy(*a);
    b, b_error := compile_factory(source);
    expect_equal(b_error, "");
    defer destroy(*b);
    expect(a.handle == b.handle);
    key := sha_key(a);
    expect_equal(key.count, 40);

    found_any := false;
    for all_factory_keys() if it == key found_any = true;
    expect(found_any);

    c, found := factory_from_sha_key(key);
    expect(found);
    expect(c.handle == a.handle);
    destroy(*c);
    // Other options, other factory.
    d, d_error := compile_factory(source, options = .["-vec"]);
    expect_equal(d_error, "");
    defer destroy(*d);
    expect(d.handle != a.handle);
    _, nothing := factory_from_sha_key("not a key");
    expect(!nothing);
} @test

factory_queries_answer :: (t: *Test) {
    factory, error := compile_factory("import(\"stdfaust.lib\"); process = os.osc(hslider(\"freq\", 440, 20, 8000, 1));", name = "query_me");
    expect_equal(error, "");
    defer destroy(*factory);
    expect_equal(factory_name(factory), "query_me");
    json := factory_json(factory);
    expect(contains(json, "\"name\": \"query_me\""), tprint("%", json));
    expect(contains(json, "\"freq\""));
    libraries := factory_libraries(factory);
    has_stdfaust := false;
    for libraries if contains(it, "stdfaust.lib") has_stdfaust = true;
    expect(has_stdfaust, tprint("%", libraries));
    expect(contains(factory_target(factory), ":"));
    expect(factory_dsp_code(factory) != "");
    expect(factory_compile_options(factory) != "");
} @test

// Runs both for 256 samples of the same input, expecting exactly the same output.
expect_same_output :: (t: *Test, a: Faust_Factory, b: Faust_Factory, tolerance: float32 = 0) {
    x, x_error := create_dsp(a);
    expect_equal(x_error, "");
    defer destroy(*x);
    y, y_error := create_dsp(b);
    expect_equal(y_error, "");
    defer destroy(*y);
    expect_equal(x.num_inputs, y.num_inputs);
    expect_equal(x.num_outputs, y.num_outputs);
    expect_equal(x.params.count, y.params.count);
    input: [256] float32;
    noise(input);
    out_x, out_y: [256] float32;
    expect(compute(*x, .[input], .[out_x]));
    expect(compute(*y, .[input], .[out_y]));
    for 0..255 if abs(out_x[it] - out_y[it]) > tolerance expect(false, tprint("sample %: % vs %", it, out_x[it], out_y[it]));
}

SAVED_SOURCE :: "import(\"stdfaust.lib\"); process = fi.lowpass(2, hslider(\"cut\", 1000, 20, 8000, 1));";

saved_factories_load_and_run_the_same :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE);
    expect_equal(error, "");
    defer destroy(*factory);

    // Each read makes a separate compile-side object, and a key that matches the original returns the original, so
    // compare outputs. A fresh process would not have the original in its table; see the file tests for that shape.
    bitcode := write_bitcode(factory);
    expect(bitcode != "");
    from_bitcode, bitcode_error := read_bitcode(bitcode);
    expect_equal(bitcode_error, "");
    defer destroy(*from_bitcode);
    expect_same_output(t, factory, from_bitcode);

    ir := write_ir(factory);
    expect(contains(ir, "define"));
    from_ir, ir_error := read_ir(ir);
    expect_equal(ir_error, "");
    defer destroy(*from_ir);
    expect_same_output(t, factory, from_ir);

    machine := write_machine_code(factory);
    expect(machine != "");
    from_machine, machine_error := read_machine_code(machine);
    expect_equal(machine_error, "");
    defer destroy(*from_machine);
    expect_same_output(t, factory, from_machine);

    _, bad := read_ir("this is not IR");
    expect(bad != "");
} @test

saved_factory_files_load_and_run_the_same :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE);
    expect_equal(error, "");
    defer destroy(*factory);
    for name: string.["test_saved.bc", "test_saved.ll", "test_saved.mc"] {
        defer file_delete(name);
        loaded: Faust_Factory;
        load_error: string;
        if name == {
            case "test_saved.bc"; expect(save_bitcode(factory, name)); loaded, load_error = load_bitcode(name);
            case "test_saved.ll"; expect(save_ir(factory, name)); loaded, load_error = load_ir(name);
            case "test_saved.mc"; expect(save_machine_code(factory, name)); loaded, load_error = load_machine_code(name);
        }
        expect_equal(load_error, "");
        defer destroy(*loaded);
        expect_same_output(t, factory, loaded);
    }
} @test

interpreter_bitcode_round_trip :: (t: *Test) {
    factory, error := compile_factory(SAVED_SOURCE, backend = .INTERPRETER);
    expect_equal(error, "");
    defer destroy(*factory);
    bitcode := write_bitcode(factory);
    expect(bitcode != "");
    loaded, load_error := read_bitcode(bitcode, backend = .INTERPRETER);
    expect_equal(load_error, "");
    defer destroy(*loaded);
    // The interpreter's bitcode is text, and writes constants to limited precision.
    expect_same_output(t, factory, loaded, tolerance = 1.0e-4);
} @test

// ---- Backends agree ---------------------------------------------------------------------------------------------------

interpreter_matches_llvm :: (t: *Test) {
    source := "import(\"stdfaust.lib\"); process = _ * 0.5 + os.osc(hslider(\"f\", 220, 20, 8000, 1)) * 0.25 : fi.lowpass(1, 3000);";
    a := compile_or_fail(t, source, .LLVM);
    defer destroy(*a);
    b := compile_or_fail(t, source, .INTERPRETER);
    defer destroy(*b);
    input: [2048] float32;
    noise(input);
    out_a, out_b: [2048] float32;
    expect(compute(*a, .[input], .[out_a]));
    expect(compute(*b, .[input], .[out_b]));
    // Two compilers: the same order of operations but not always the same rounding.
    for out_a expect(abs(it - out_b[it_index]) < 1.0e-5, tprint("sample %: % vs %", it_index, it, out_b[it_index]));
    expect(out_a[1000] != 0);
} @test

// ---- Standard library -------------------------------------------------------------------------------------------------

every_embedded_library_is_importable :: (t: *Test) {
    names := embedded_libraries();
    expect(names.count >= 40, tprint("only % libraries", names.count));
    has :: (names: [] string, name: string) -> bool {
        for names if it == name return true;
        return false;
    }
    expect(has(names, "stdfaust.lib"));
    expect(has(names, "oscillators.lib"));
    expect(has(names, "filters.lib"));
    expect(contains(embedded_library("stdfaust.lib"), "library(\"oscillators.lib\")"));
    expect_equal(embedded_library("no_such.lib"), "");

    for names {
        if !ends_with(it, ".lib") || contains(it, "/") continue;
        // Fails the same way against the files on disk: upstream's doc.lib clashes with a local definition in basics.lib.
        if it == "doc.lib" continue;
        source := tprint("import(\"%\"); process = _;", it);
        factory, error := compile_factory(source, backend = .INTERPRETER);
        expect_equal(error, "");
        destroy(*factory);
    }
} @test

a_library_in_a_subfolder_finds_its_neighbours :: (t: *Test) {
    // stdfaust.lib's `dx` is dx7/dx7.lib, whose operator.lib imports pitchenv.lib by bare name.
    factory, error := compile_factory("import(\"stdfaust.lib\"); process = dx.fdbkscalef(0);", backend = .INTERPRETER);
    expect_equal(error, "");
    destroy(*factory);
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
    defer destroy(*dsp);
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
    defer destroy(*factory);
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer destroy(*dsp);
    input := float32.[4];
    out: [1] float32;
    expect(compute(*dsp, .[input], .[out]));
    same(out[0], 8);
} @test

// ---- Tools ------------------------------------------------------------------------------------------------------------

version_and_target :: (t: *Test) {
    expect(begins_with(version(), "2.95.5"), version());
    expect(contains(version(), "23.1.3"), version());
    expect(contains(machine_target(), ":"));
    expect_equal(FAUST_VERSION, "2.95.5");
} @test

sha1_matches_the_published_vector :: (t: *Test) {
    push_allocator(temp);
    expect_equal(to_upper_copy(sha1("abc")), "A9993E364706816ABA3E25717850C26C9CD0D89D");
} @test

expanding_inlines_the_libraries :: (t: *Test) {
    expanded, key, error := expand_source("import(\"stdfaust.lib\"); process = os.osc(440);");
    expect_equal(error, "");
    expect(contains(expanded, "process"));
    expect(key != "");
    expect(!contains(expanded, "import("));
    _, _, bad := expand_source("process = oops;");
    expect(bad != "");
} @test

translating_to_c :: (t: *Test) {
    code, error := translate("process = *(0.5);", "c", name = "half");
    expect_equal(error, "");
    expect(contains(code, "computehalf") || contains(code, "compute"), tprint("%", code));
    _, bad := translate("process = oops;", "c");
    expect(bad != "");
} @test

// ---- Signals and boxes ------------------------------------------------------------------------------------------------

a_program_built_from_signals :: (t: *Test) {
    begin_lib_context();
    defer end_lib_context();
    // out = in * 0.5 + 1
    out := C.CsigAdd(C.CsigMul(C.CsigInput(0), C.CsigReal(0.5)), C.CsigInt(1));
    factory, error := compile_factory_from_signals("from_signals", .[out]);
    expect_equal(error, "");
    defer destroy(*factory);

    // A nested compile from text would destroy `out`'s state, so it is refused.
    _, refused := compile_factory("process = _;");
    expect(refused != "");

    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer destroy(*dsp);
    input := float32.[0, 1, 2, -2];
    want := float32.[1, 1.5, 2, 0];
    output: [4] float32;
    expect(compute(*dsp, .[input], .[output]));
    for output same(it, want[it_index]);
} @test

a_program_built_from_boxes :: (t: *Test) {
    begin_lib_context();
    defer end_lib_context();
    // process = _ * 3
    box := C.CboxSeq(C.CboxPar(C.CboxWire(), C.CboxReal(3)), C.CboxMul());
    factory, error := compile_factory_from_box("from_boxes", box);
    expect_equal(error, "");
    defer destroy(*factory);
    dsp, instance_error := create_dsp(factory);
    expect_equal(instance_error, "");
    defer destroy(*dsp);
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
        if error { job.failures += 1; continue; }
        input: [32] float32;
        output: [32] float32;
        for * input it.* = cast(float32) it_index;
        compute(*dsp, .[input], .[output]);
        for output if it != input[it_index] * gain job.failures += 1;
        destroy(*dsp);
        reset_temporary_storage();
    }
    return 0;
}

compiling_on_several_threads_at_once :: (t: *Test) {
    jobs: [4] Thread_Job;
    threads: [4] Thread;
    for * threads {
        jobs[it_index].index = it_index;
        thread_init(it, compile_on_a_thread);
        it.data = *jobs[it_index];
        thread_start(it);
    }
    for * threads {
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
    for * input it.* = cast(float32) it_index;
    while !job.done {
        compute(job.dsp, .[input], .[output]);
        for output if it != input[it_index] * 2 job.failures += 1;
        job.blocks += 1;
    }
    return 0;
}

audio_runs_while_another_thread_compiles :: (t: *Test) {
    dsp := compile_or_fail(t, "process = *(2);");
    defer destroy(*dsp);
    job: Audio_Job;
    job.dsp = *dsp;
    thread: Thread;
    thread_init(*thread, audio_on_a_thread);
    thread.data = *job;
    thread_start(*thread);

    for 1..6 {
        other, error := compile_dsp(tprint("import(\"stdfaust.lib\"); process = fi.lowpass(%, 1000);", it));
        expect_equal(error, "");
        destroy(*other);
    }
    job.done = true;
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    expect(job.blocks > 0);
    expect_equal(job.failures, 0);
} @test
