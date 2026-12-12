// Parameter scales (Param_Scale in params.jai): the curve between a host's or knob's 0 to 1 and a parameter's range,
// in this program with no adapter, and the GUI's knobs through it. The formats' use of it is in tests/examples.jai,
// through the Faust lowpass, whose cutoff is scale=log.
//
// Values worked out independently, in Python (math.sqrt, math.log, math.e):
// - log over 20 to 20000 Hz: half way is sqrt(20 x 20000) = 632.4555320336759; a third is 20 x 1000^(1/3) = 200;
//   1000 Hz is at ln(50)/ln(1000) = 0.5663233347786729; one wheel notch (0.02) from 20 is 20 x 1000^0.02 =
//   22.963072429937657;
// - skew over 0 to 10 with centre 1: n^k with 0.5^k = 0.1, so a quarter is 10 x 0.25^k = 10 x 0.01 = 0.1;
// - exp (Faust's) over 0 to 1: half way is ln((1 + e)/2) = 0.6201145069582775, and 0.5 is at (sqrt(e) - 1)/(e - 1) =
//   0.3775406687981455.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin";
#import "audio-plugin/gui";

Scaled :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.scaled", name = "Scaled", vendor = "jai-libs"};
    cutoff: float64 = 20;       @Param(min=20,max=20000,unit=Hz,scale=log)
    amount: float64 = 1;        @Param(min=0,max=10,centre=1)
    shape: float64 = 0.5;       @Param(min=0,max=1,scale=exp)
    plain_one: float = 0.5;     @Param(min=0,max=1,scale=linear)
    steps: s32 = 3;             @Param(min=0,max=10)
    process :: (s: *Scaled, b: *Process_Block) {}
}

SCALED :: #run collect_params(Scaled);

close_to :: (got: float64, want: float64, relative: float64 = 1.0e-14) -> bool {
    if abs(got - want) <= relative * max(abs(want), 1.0e-300) return true;
    return false;
}

notes_set_the_scale :: (t: *Test) {
    expect_equal(SCALED[0].scale, Param_Scale.LOG);
    expect(SCALED[1].scale == .SKEW && SCALED[1].centre == 1, tprint("%", SCALED[1]));      // centre= implies skew
    expect_equal(SCALED[2].scale, Param_Scale.EXP);
    expect_equal(SCALED[3].scale, Param_Scale.LINEAR);
    expect_equal(SCALED[4].scale, Param_Scale.LINEAR);
} @test

log_half_way_is_the_geometric_mean :: (t: *Test) {
    p := SCALED[0];
    got := param_from_normalized(p, 0.5);
    expect(close_to(got, 632.4555320336759), tprint("half way is %", got));
    expect(close_to(param_from_normalized(p, cast(float64) 1 / 3), 200.0, 1.0e-13), tprint("a third is %", param_from_normalized(p, cast(float64) 1 / 3)));
    expect(close_to(param_to_normalized(p, 632.4555320336759), 0.5));
    expect(close_to(param_to_normalized(p, 1000), 0.5663233347786729));
    // The endpoints are exact, and outside the range clamps.
    expect_equal(param_from_normalized(p, 0), 20.0);
    expect_equal(param_from_normalized(p, 1), 20000.0);
    expect_equal(param_to_normalized(p, 20), 0.0);
    expect_equal(param_to_normalized(p, 20000), 1.0);
    expect_equal(param_to_normalized(p, 5), 0.0);
    expect_equal(param_to_normalized(p, 1.0e9), 1.0);
    expect_equal(param_from_normalized(p, -1), 20.0);
    expect_equal(param_from_normalized(p, 2), 20000.0);
    expect_equal(param_from_normalized(p, FLOAT64_NAN), 20.0);
    expect_equal(param_to_normalized(p, FLOAT64_NAN), 0.0);
} @test

skew_hits_its_centre :: (t: *Test) {
    p := SCALED[1];
    expect(close_to(param_from_normalized(p, 0.5), 1.0), tprint("half way is %", param_from_normalized(p, 0.5)));
    expect(close_to(param_to_normalized(p, 1), 0.5));
    expect(close_to(param_from_normalized(p, 0.25), 0.1, 1.0e-13), tprint("a quarter is %", param_from_normalized(p, 0.25)));
    expect_equal(param_from_normalized(p, 0), 0.0);
    expect_equal(param_from_normalized(p, 1), 10.0);
    // A centre half way is linear.
    q := p;
    q.centre = 5;
    expect(close_to(param_from_normalized(q, 0.3), 3.0, 1.0e-14), tprint("%", param_from_normalized(q, 0.3)));
} @test

exp_is_fausts :: (t: *Test) {
    p := SCALED[2];
    expect(close_to(param_from_normalized(p, 0.5), 0.6201145069582775), tprint("half way is %", param_from_normalized(p, 0.5)));
    expect(close_to(param_to_normalized(p, 0.5), 0.3775406687981455), tprint("0.5 is at %", param_to_normalized(p, 0.5)));
    expect_equal(param_from_normalized(p, 0), 0.0);
    expect_equal(param_from_normalized(p, 1), 1.0);
} @test

linear_is_unchanged :: (t: *Test) {
    p := SCALED[3];
    expect_equal(param_from_normalized(p, 0.25), 0.25);
    expect_equal(param_to_normalized(p, 0.75), 0.75);
    gain := p;
    gain.min, gain.max = -60, 24;
    expect(close_to(param_to_normalized(gain, -6.0206), cast(float64) 53.9794 / 84), tprint("%", param_to_normalized(gain, -6.0206)));
} @test

// Every scale, across the range: the two directions undo each other, and the curve only goes up.
round_trips_are_exact_and_monotonic :: (t: *Test) {
    for p: SCALED {
        if p.flags & .STEPPED continue;
        previous: float64 = -FLOAT64_INFINITY;
        worst_n, worst_v: float64;
        N :: 4000;
        for i: 0..N {
            n := cast(float64) i / N;
            v := param_from_normalized(p, n);
            expect(above(v, previous), tprint("% isn't increasing at n = %: % after %", p.name, n, v, previous));
            if !above(v, previous) break;
            previous = v;
            worst_n = worse(worst_n, abs(param_to_normalized(p, v) - n));
            plain := p.min + (p.max - p.min) * n;
            back := param_from_normalized(p, param_to_normalized(p, plain));
            worst_v = worse(worst_v, abs(back - plain) / max(abs(plain), 1.0e-3));
        }
        expect(below(worst_n, 1.0e-13), tprint("% normalized round trip off by %", p.name, worst_n));
        expect(below(worst_v, 1.0e-12), tprint("% plain round trip off by % (relative)", p.name, worst_v));
    }
} @test

// Stepped values take equal shares of 0 to 1, as in VST3's SDK, and k steps up is k / steps.
steps_take_equal_shares :: (t: *Test) {
    p := SCALED[4];     // 0 to 10
    for k: 0..10 {
        n := param_to_normalized(p, cast(float64) k);
        expect(close_to(n, cast(float64) k / 10), tprint("% is at %", k, n));
        expect_equal(param_from_normalized(p, n), cast(float64) k);
    }
    three: Param_Info;
    three.kind, three.flags, three.min, three.max = .ENUM, .STEPPED | .ENUM, 0, 2;
    expect_equal(param_from_normalized(three, 0.33), 0.0);
    expect_equal(param_from_normalized(three, 0.34), 1.0);
    expect_equal(param_from_normalized(three, 0.66), 1.0);
    expect_equal(param_from_normalized(three, 0.67), 2.0);
    expect_equal(param_to_normalized(three, 1), 0.5);
} @test

// A run-time parameter with a scale it can't have is left out, as other bad ones are; a good one keeps it.
runtime_params_keep_their_scale :: (t: *Test) {
    extra := Param_Info.[
        .{id = 1, name = "Freq", kind = .FLOAT64, offset = 0, min = 20, max = 20000, default_value = 440, scale = .LOG},
        .{id = 2, name = "Zero", kind = .FLOAT64, offset = 8, min = 0, max = 1, scale = .LOG},
        .{id = 3, name = "Count", kind = .INT, size = 4, offset = 16, min = 1, max = 8, default_value = 1, scale = .LOG},
        .{id = 4, name = "Skewed", kind = .FLOAT64, offset = 24, min = 0, max = 1, scale = .SKEW, centre = 0.25},
        .{id = 5, name = "Off centre", kind = .FLOAT64, offset = 32, min = 0, max = 1, scale = .SKEW, centre = 2},
        .{id = 6, name = "NaN centre", kind = .FLOAT64, offset = 40, min = 0, max = 1, scale = .SKEW, centre = FLOAT64_NAN},
        .{id = 7, name = "NaN min", kind = .FLOAT64, offset = 48, min = FLOAT64_NAN, max = 1, scale = .LOG},
        .{id = 8, name = "NaN max", kind = .FLOAT64, offset = 48, min = 0, max = FLOAT64_NAN},
        .{id = 9, name = "NaN default", kind = .FLOAT64, offset = 48, min = 0, max = 1, default_value = FLOAT64_NAN},
    ];
    joined := join_runtime_params(.[], extra, 64, "test");
    // It lives as long as the library, as for a plugin class; heap() is the module's own allocator.
    expect_equal(joined.count, 2);
    if joined.count != 2 return;
    expect(joined[0].name == "Freq" && joined[0].scale == .LOG);
    expect(joined[1].name == "Skewed" && joined[1].scale == .SKEW);
    expect(close_to(param_from_normalized(joined[0], 0.5), 632.4555320336759));
} @test

// The state keeps plain values, so a scale changes nothing stored: the same bytes as a linear parameter would give.
state_keeps_plain_values :: (t: *Test) {
    class := make_plugin_class(Scaled);
    values := float64.[632.4555320336759, 1, 0.5, 0.5, 3];
    bytes: [..] u8;
    defer array_free(bytes);
    encode_state(*class, values, *bytes);
    // The first entry: cutoff's id, then 632.4555320336759 as a little-endian float64 (Python struct.pack('<d')).
    WANT :: u8.[0x59, 0x97, 0xFA, 0xED, 0xA4, 0xC3, 0x83, 0x40];
    for WANT expect_equal(bytes[16 + 4 + it_index], it);
    read: [5] float64;
    expect_equal(decode_state(*class, bytes, read), "");
    for read expect_equal(it, values[it_index]);
} @test

// --- The GUI's knobs: the first cell's knob is at (60, 84), and DRAG_PIXELS (200) of drag is its whole travel.

Knob_Host :: struct { values: [8] float64; }
knob_begin :: (data: *void, index: int) {}
knob_perform :: (data: *void, index: int, value: float64) { (cast(*Knob_Host) data).values[index] = value; }
knob_end :: (data: *void, index: int) {}
knob_value :: (data: *void, index: int) -> float64 { return (cast(*Knob_Host) data).values[index]; }

knob_event :: (e: *Editor, kind: type_of(Ui_Event.kind), x: float64, y: float64, time := 0, notches := 0.0) {
    ev := Ui_Event.{kind = kind, x = x, y = y, time_ms = time, wheel = notches};
    render(e, *ev);
}

a_log_knob_drags_and_wheels_through_the_curve :: (t: *Test) {
    class := make_plugin_class(Scaled);
    host: Knob_Host;
    instance := create_instance(*class);
    for class.params host.values[it_index] = it.default_value;
    e := create_editor(instance, .{*host, knob_begin, knob_perform, knob_end, knob_value}, 1);
    defer { destroy_editor(e); destroy_instance(instance); }
    // From 20 Hz, up half the travel: the geometric midpoint, not the linear 10010 Hz.
    knob_event(e, .PRESS, 60, 84);
    knob_event(e, .MOVE, 60, 84 - 100);
    knob_event(e, .RELEASE, 60, 84 - 100);
    expect(close_to(host.values[0], 632.4555320336759, 1.0e-12), tprint("half the travel gave % Hz", host.values[0]));
    // Back to 20, then a wheel notch: 0.02 of the travel.
    host.values[0] = 20;
    knob_event(e, .WHEEL, 60, 84, notches = 1);
    expect(close_to(host.values[0], 22.963072429937657, 1.0e-12), tprint("a notch gave % Hz", host.values[0]));
} @test

// --- Notes the core refuses, at compile time, with a message naming the field.

compile_errors_are_clear :: (t: *Test) {
    Case :: struct { note: string; field_type: string; message: string; }
    CASES :: Case.[
        .{"min=0,max=1,scale=log", "float", "scale=log needs min above 0"},
        .{"min=-1,max=1,scale=log", "float", "scale=log needs min above 0"},
        .{"min=0,max=1,scale=skew", "float", "needs centre="},
        .{"min=0,max=1,centre=3", "float", "centre= strictly between"},
        .{"min=1,max=8,scale=log", "s32", "is for continuous (float) parameters"},
        .{"min=1,max=8,scale=cubic", "float", "known scales are linear, log, exp and skew"},
        .{"min=1,max=8,scale=log,centre=2", "float", "only scale=skew uses"},
    ];
    dir := copy_string(temp_dir(t),, temp);
    root := tprint("%..", #filepath);
    for CASES {
        path := tprint("%/bad_%.jai", dir, it_index);
        source := tprint("#import \"audio-plugin\";\nBad :: struct { knob: % = 1; @Param(%) }\n#run collect_params(Bad);\nmain :: () {}\n", it.field_type, it.note);
        write_entire_file(path, source);
        result, out, err := run_command("jaic", path, "-import_dir", tprint("%/..", root), "-exe", tprint("%/bad_%.bin", dir, it_index), working_directory = dir, capture_and_return_output = true,, temp);
        text := tprint("%\n%", out, err);
        expect(result.exit_code != 0, tprint("@Param(%) on a % compiled", it.note, it.field_type));
        expect(contains(text, it.message) && contains(text, "knob"), tprint("@Param(%): the error doesn't say \"%\" and name the field:\n%", it.note, it.message, text));
    }
} @test
