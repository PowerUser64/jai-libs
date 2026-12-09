// The Faust JIT example through the test host. It builds the plugin, then makes a folder per test program under
// .build/cases/, each with a copy of the plugin and the program as FaustJit.dsp beside it, so each copy compiles its
// own program when it loads, as it would beside a user's file.
//
// Independent values, worked out in Python:
// - comb.dsp is y[n] = g (x[n] + x[n-d]) / 2, so |H(f)| = g |cos(pi f d / SR)|: at SR 48000 and d = 1, 0.92387953 at
//   6000 Hz, 0.70710678 at 12000 Hz, 0.38268343 at 18000 Hz; with d = 2 and g = 0.5, 0.35355339 at 6000 Hz and 0 at
//   12000 Hz. 10^(-6.0206/20) = 0.49999999501.
// - the default program's one-pole lowpass, |H| = (1 - p) / |1 - p e^(-jw)| with p = exp(-2 pi fc / SR) and
//   w = 2 pi f / SR: 0.99927462 at 1000 Hz and 0.94246356 at 10000 Hz with fc = 20000; 0.70761144 at 1000 Hz and
//   0.24532604 at 4000 Hz with fc = 1000.
// - parameter ids, FNV-1a (32 bits) of the control paths: "/FaustJit/gain" 0x7B73B106, "/FaustJit/delay" 0xAE6622F0,
//   "/FaustJit/mix" 0x61EFAEA9; and -6.0206 as a little-endian double is be30992a181518c0, 2.0 is 0000000000000040.
#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin/host";

ID :: "org.jai-libs.audio-plugin.faust-jit";
SR :: 48000.0;
BLOCK :: 512;
GAIN_ID :: 0x7B73B106;
DELAY_ID :: 0xAE6622F0;
MIX_ID :: 0x61EFAEA9;

faust_jit :: (t: *Test) {
    print_the_cpu();
    build_plugin_and_cases();
    the_default_program_has_its_controls_as_parameters();
    the_default_program_filters_as_its_formula_says();
    a_program_beside_the_plugin_is_compiled_when_it_loads();
    its_parameters_change_the_response();
    a_parameter_change_lands_on_its_sample();
    state_holds_the_controls_by_id();
    a_changed_program_keeps_what_it_can_of_a_state();
    a_mono_program_runs_on_each_channel();
    a_broken_program_is_reported_and_passes_sound_through();
    other_formats_compile_the_same_program();
    tone_is_logarithmic_from_its_scale_metadata();
} @test

#scope_file

// Shown only if the test fails. libfaust's JIT compiles for the CPU LLVM names, with no list of features, so its code
// depends on the machine, and one CI run of this test died of SIGILL in code outside any library, which passed on
// another runner. Should it happen again, this says on which CPU.
print_the_cpu :: () {
    #if OS == .LINUX {
        text, ok := read_entire_file("/proc/cpuinfo", log_errors = false);
        if !ok return;
        model, flags := false;
        for line: split(text, "\n") {
            if !model && begins_with(line, "model name") { print("%\n", line); model = true; }
            if !flags && begins_with(line, "flags") { print("%\n", line); flags = true; }
            if model && flags break;
        }
    }
}

#if OS == .WINDOWS      VST2_SUFFIX :: ".dll";
else #if OS == .MACOS   VST2_SUFFIX :: ".vst";
else                    VST2_SUFFIX :: ".so";

here :: () -> string { return tprint("%..", #filepath); }
case_dir :: (name: string) -> string { return tprint("%/.build/cases/%", here(), name); }

build_plugin_and_cases :: () {
    push_allocator(temp);   // the file procedures' own lists
    root := tprint("%/../..", here());      // libs/audio-plugin
    result, out, err := run_command("jaic", "examples/faust_jit/build.jai", "-import_dir", "..", working_directory = root, capture_and_return_output = true,, temp);
    assert(result.exit_code == 0, "building the example failed:\n%\n%", out, err);
    for name: string.["comb", "comb_changed", "mono", "broken"] {
        dir := case_dir(name);
        if file_exists(dir) delete_directory_tree(dir);
        make_directory_if_it_does_not_exist(dir, recursive = true);
        for plugin: string.["FaustJit.clap", "FaustJit.vst3", tprint("FaustJit%", VST2_SUFFIX)] {
            from := tprint("%/%", here(), plugin);
            to := tprint("%/%", dir, plugin);
            if is_directory(from) {
                #if OS == .MACOS ok := run_command("cp", "-R", from, to).exit_code == 0;   // keeps the signature's links
                else ok := copy_directory(from, to);
                assert(ok, "can't copy % to %", from, to);
            } else {
                assert(copy_file(from, to), "can't copy % to %", from, to);
            }
        }
        assert(copy_file(tprint("%/tests/%.dsp", here(), name), tprint("%/FaustJit.dsp", dir)));
    }
}

open_case :: (library: *Clap_Library, name: string) -> Clap_Instance, ok: bool {
    path := ifx name then tprint("%/FaustJit.clap", case_dir(name)) else tprint("%/FaustJit.clap", here());
    lib, error := open_clap(path);
    expect_equal(error, "");
    if error return .{}, false;
    library.* = lib;
    plugin, plugin_error := create_plugin(library, ID, SR, BLOCK);
    expect_equal(plugin_error, "");
    return plugin, plugin_error == "";
}

sine :: (frames: int, f: float64, amplitude := 1.0) -> [] float {
    x := NewArray(frames, float,, temp);
    for * x it.* = cast(float) (amplitude * sin(TAU64 * f * it_index / SR));
    return x;
}

// Runs `left` and `right` through the plugin in blocks; gives both outputs.
run :: (plugin: Clap_Instance, left: [] float, right: [] float) -> [] float, [] float {
    frames := left.count;
    out_l := NewArray(frames, float,, temp);
    out_r := NewArray(frames, float,, temp);
    at := 0;
    while at < frames {
        n := min(BLOCK, frames - at);
        expect(process(plugin, .[array_view(left, at, n), array_view(right, at, n)], .[array_view(out_l, at, n), array_view(out_r, at, n)]));
        at += n;
    }
    return out_l, out_r;
}

// The amplitude of the component at `f` Hz in `x`, by a Hann-windowed DFT at exactly that frequency.
amplitude_at :: (x: [] float, f: float64) -> float64 {
    re, im, weights: float64;
    n := x.count;
    for 0..n - 1 {
        w := 0.5 - 0.5 * cos(TAU64 * it / n);
        a := TAU64 * f * it / SR;
        re += w * x[it] * cos(a);
        im -= w * x[it] * sin(a);
        weights += w;
    }
    return 2 * sqrt(re * re + im * im) / weights;
}

// The gain at `f`: a second of sine, measured over its second half, after the program settles.
gain_at :: (plugin: Clap_Instance, f: float64, amplitude := 1.0) -> float64 {
    x := sine(48000, f, amplitude);
    out, _ := run(plugin, x, x);
    return amplitude_at(array_view(out, 24000, 24000), f) / amplitude;
}

param_index :: (plugin: Clap_Instance, id: u32) -> int {
    for plugin.params if it.id == id return it_index;
    return -1;
}

reset_plugin :: (plugin: Clap_Instance) {
    plugin.plugin.stop_processing(plugin.plugin);
    plugin.plugin.reset(plugin.plugin);
    plugin.plugin.start_processing(plugin.plugin);
}

the_default_program_has_its_controls_as_parameters :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "");
    defer { close(*plugin); close(*library); }
    if !ok return;
    expect_equal(plugin.params.count, 3);
    if plugin.params.count != 3 return;
    // In the order Faust's interface gives, which sorts a group's controls by label.
    names := string.["Drive", "Level", "Tone"];
    ids := u32.[1, 3, 2];       // [id:n] in FaustJit.dsp
    mins := float64.[0, -36, 200];
    maxs := float64.[36, 12, 20000];
    defaults := float64.[0, 0, 20000];
    for p, i: plugin.params {
        expect_equal(p.id, ids[i]);
        expect_equal(p.name, names[i]);
        expect(p.min == mins[i] && p.max == maxs[i] && p.default_value == defaults[i], tprint("%", p));
    }
    expect_equal(value_to_text(plugin, 1, 6), "6.0 dB");
    expect_equal(value_to_text(plugin, 2, 1000), "1000 Hz");
}

the_default_program_filters_as_its_formula_says :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "");
    defer { close(*plugin); close(*library); }
    if !ok return;
    // A quiet sine, so tanh is linear to within 1e-9 and only the tone filter shows.
    for f, i: float64.[1000, 10000] {
        want := float64.[0.99927462, 0.94246356][i];
        got := gain_at(plugin, f, 0.001);
        expect(abs(got - want) < 2.0e-4, tprint("tone at 20000 Hz: at % Hz the gain is %, the formula says %", f, got, want));
        reset_plugin(plugin);
    }
    set_param(plugin, 2, 1000);
    for f, i: float64.[1000, 4000] {
        want := float64.[0.70761144, 0.24532604][i];
        got := gain_at(plugin, f, 0.001);
        expect(abs(got - want) < 2.0e-4, tprint("tone at 1000 Hz: at % Hz the gain is %, the formula says %", f, got, want));
        reset_plugin(plugin);
    }
}

a_program_beside_the_plugin_is_compiled_when_it_loads :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "comb");
    defer { close(*plugin); close(*library); }
    if !ok return;
    expect_equal(plugin.params.count, 2);
    if plugin.params.count != 2 return;
    g := plugin.params[param_index(plugin, GAIN_ID)];      // panics, as a failure, if either id is missing
    d := plugin.params[param_index(plugin, DELAY_ID)];
    expect(g.id == GAIN_ID && g.name == "gain" && g.min == -60 && g.max == 12 && g.default_value == 0, tprint("%", g));
    expect(!(g.flags & xx C.CLAP_PARAM.IS_STEPPED), "gain shouldn't be stepped");
    expect(d.id == DELAY_ID && d.name == "delay" && d.min == 1 && d.max == 64 && d.default_value == 1, tprint("%", d));
    expect((d.flags & xx C.CLAP_PARAM.IS_STEPPED) != 0, "delay, a whole-number entry, should be stepped");
    expect_equal(value_to_text(plugin, GAIN_ID, -6.0206), "-6.02 dB");
    for f, i: float64.[6000, 12000, 18000] {
        want := float64.[0.92387953, 0.70710678, 0.38268343][i];
        got := gain_at(plugin, f);
        expect(abs(got - want) < 2.0e-4, tprint("comb: at % Hz the gain is %, the formula says %", f, got, want));
        reset_plugin(plugin);
    }
}

its_parameters_change_the_response :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "comb");
    defer { close(*plugin); close(*library); }
    if !ok return;
    set_param(plugin, GAIN_ID, -6.0206);
    set_param(plugin, DELAY_ID, 2);
    got := gain_at(plugin, 6000);
    expect(abs(got - 0.35355339) < 2.0e-4, tprint("d = 2, g = 0.5: at 6000 Hz the gain is %, the formula says 0.35355339", got));
    reset_plugin(plugin);
    got = gain_at(plugin, 12000);
    expect(got < 2.0e-4, tprint("d = 2: 12000 Hz should cancel, and has gain %", got));
}

a_parameter_change_lands_on_its_sample :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "comb");
    defer { close(*plugin); close(*library); }
    if !ok return;
    // DC of 1: the output is g from the second sample on, so it steps from 1 to 0.5 exactly where the gain changes.
    ones := NewArray(BLOCK, float,, temp);
    for * ones it.* = 1;
    out_l := NewArray(BLOCK, float,, temp);
    out_r := NewArray(BLOCK, float,, temp);
    set_param(plugin, GAIN_ID, -6.0206, time = 100);
    expect(process(plugin, .[ones, ones], .[out_l, out_r]));
    expect_equal(out_l[0], 0.5);    // x[-1] is 0
    for 1..99 if abs(out_l[it] - 1) > 1.0e-6 { expect(false, tprint("sample % is %, before the change at 100", it, out_l[it])); break; }
    for 100..BLOCK - 1 if abs(out_l[it] - 0.5) > 1.0e-6 { expect(false, tprint("sample % is %, after the change at 100", it, out_l[it])); break; }
    for 0..BLOCK - 1 if out_l[it] != out_r[it] { expect(false, tprint("the channels differ at sample %", it)); break; }
}

COMB_STATE :: u8.[
    #char "J", #char "A", #char "P", #char "S", 1, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0,
    0xF0, 0x22, 0x66, 0xAE, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x40,   // delay: 2
    0x06, 0xB1, 0x73, 0x7B, 0xBE, 0x30, 0x99, 0x2A, 0x18, 0x15, 0x18, 0xC0,   // gain: -6.0206
];

state_holds_the_controls_by_id :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "comb");
    defer { close(*plugin); close(*library); }
    if !ok return;
    set_param(plugin, GAIN_ID, -6.0206);
    set_param(plugin, DELAY_ID, 2);
    run(plugin, sine(BLOCK, 100), sine(BLOCK, 100));
    bytes, saved := save_state(plugin);
    defer array_free(bytes);
    expect(saved);
    // The state holds the values the host set, as doubles, though the program's controls are float32.
    expect(bytes.count == COMB_STATE.count && memcmp(bytes.data, COMB_STATE.data, bytes.count) == 0, tprint("state: %", bytes));

    other_library: Clap_Library;
    other, other_ok := open_case(*other_library, "comb");
    defer { close(*other); close(*other_library); }
    if !other_ok return;
    expect(load_state(other, COMB_STATE));
    v, _ := param_value(other, DELAY_ID);
    expect_equal(v, 2.0);
    got := gain_at(other, 6000);
    expect(abs(got - 0.35355339) < 2.0e-4, tprint("after loading the state, at 6000 Hz the gain is %", got));
}

a_changed_program_keeps_what_it_can_of_a_state :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "comb_changed");
    defer { close(*plugin); close(*library); }
    if !ok return;
    expect_equal(plugin.params.count, 2);
    expect(param_index(plugin, GAIN_ID) >= 0 && param_index(plugin, MIX_ID) >= 0 && param_index(plugin, DELAY_ID) == -1, tprint("%", plugin.params));
    set_param(plugin, MIX_ID, 0.25);
    run(plugin, sine(BLOCK, 100), sine(BLOCK, 100));     // the change goes to the plugin with a block
    // comb.dsp's state: gain is still there and is restored; delay is gone and skipped; mix goes back to its default.
    expect(load_state(plugin, COMB_STATE));
    g, _ := param_value(plugin, GAIN_ID);
    m, _ := param_value(plugin, MIX_ID);
    expect(abs(g - -6.0206) < 1.0e-5, tprint("gain is %", g));
    expect_equal(m, 1.0);
    got := gain_at(plugin, 12000);
    expect(abs(got - 0.35355339) < 2.0e-4, tprint("changed program, d = 1, g = 0.5: at 12000 Hz the gain is %", got));
}

a_mono_program_runs_on_each_channel :: () {
    library: Clap_Library;
    plugin, ok := open_case(*library, "mono");
    defer { close(*plugin); close(*library); }
    if !ok return;
    expect_equal(plugin.params.count, 0);
    left := sine(BLOCK * 3, 440);
    right := sine(BLOCK * 3, 1000);
    out_l, out_r := run(plugin, left, right);
    for 0..left.count - 1 {
        if out_l[it] != left[it] * 0.25 || out_r[it] != right[it] * 0.25 {
            expect(false, tprint("sample %: % and %, from % and %", it, out_l[it], out_r[it], left[it], right[it]));
            break;
        }
    }
}

a_broken_program_is_reported_and_passes_sound_through :: () {
    error_file := tprint("%/FaustJit.error.txt", case_dir("broken"));
    library: Clap_Library;
    plugin, ok := open_case(*library, "broken");
    defer { close(*plugin); close(*library); }
    if !ok return;
    expect_equal(plugin.params.count, 0);
    text, has_file := read_entire_file(error_file, log_errors = false,, temp);
    expect(has_file, "no FaustJit.error.txt beside the broken program");
    expect(contains(text, "didn't compile") && contains(text, "oops"), tprint("the error file says: %", text));
    left := sine(BLOCK * 2, 440);
    right := sine(BLOCK * 2, 1000);
    out_l, out_r := run(plugin, left, right);
    for 0..left.count - 1 {
        if out_l[it] != left[it] || out_r[it] != right[it] { expect(false, tprint("sample % isn't passed through", it)); break; }
    }
    // A program that compiles again removes the stale error file: the comb case never has one.
    expect(!file_exists(tprint("%/FaustJit.error.txt", case_dir("comb"))));
}

other_formats_compile_the_same_program :: () {
    input := sine(48000, 12000);
    {
        library, error := open_vst3(tprint("%/FaustJit.vst3", case_dir("comb")));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error {
                expect_equal(plugin.params.count, 2);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 {
                    in := array_view(input, at * BLOCK, BLOCK);
                    expect(process(plugin, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]));
                }
                got := amplitude_at(array_view(out, 24000, 24000 - 384), 12000);
                expect(abs(got - 0.70710678) < 2.0e-4, tprint("VST3: at 12000 Hz the gain is %", got));
            }
        }
    }
    {
        library, error := open_vst2(tprint("%/FaustJit%", case_dir("comb"), VST2_SUFFIX));
        defer close(*library);
        expect_equal(error, "");
        plugin, plugin_error := create_vst2_plugin(*library, SR, BLOCK);
        defer close(*plugin);
        expect_equal(plugin_error, "");
        if !plugin_error {
            expect_equal(plugin.instance.effect.num_params, 2);
            out := NewArray(48000, float,, temp);
            r := NewArray(BLOCK, float,, temp);
            for at: 0..48000 / BLOCK - 1 {
                in := array_view(input, at * BLOCK, BLOCK);
                expect(process(plugin, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]));
            }
            got := amplitude_at(array_view(out, 24000, 24000 - 384), 12000);
            expect(abs(got - 0.70710678) < 2.0e-4, tprint("VST 2: at 12000 Hz the gain is %", got));
        }
    }
    // An Audio Unit is found through the system, which may give the installed copy, so it runs the default program.
    #if OS == .MACOS {
        unit, error := open_au(tprint("%/FaustJit.component", here()), SR, BLOCK);
        defer close(*unit);
        expect_equal(error, "");
        if !error {
            expect_equal(unit.params.count, 3);
            quiet := sine(48000, 10000, 0.001);
            out := NewArray(48000, float,, temp);
            r := NewArray(BLOCK, float,, temp);
            for at: 0..48000 / BLOCK - 1 {
                in := array_view(quiet, at * BLOCK, BLOCK);
                expect_equal(process(unit, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]), 0);
            }
            got := amplitude_at(array_view(out, 24000, 24000 - 384), 10000) / 0.001;
            expect(abs(got - 0.94246356) < 2.0e-4, tprint("AU: at 10000 Hz the gain is %", got));
        }
    }
}

// FaustJit.dsp's Tone has [scale:log] over 200 to 20000 Hz: continuous (not stepped, though its step is 1), and a
// VST3 host's normalized 0.5 is the geometric mean, sqrt(200 x 20000) = 2000 Hz; the default 20000 is at 1.
tone_is_logarithmic_from_its_scale_metadata :: () {
    {
        library: Clap_Library;
        plugin, ok := open_case(*library, "");
        defer { close(*plugin); close(*library); }
        if ok {
            tone := plugin.params[param_index(plugin, 2)];
            expect(!(tone.flags & xx C.CLAP_PARAM.IS_STEPPED), "Tone, a [scale:log] slider, shouldn't be stepped");
            expect(tone.min == 200 && tone.max == 20000, tprint("%", tone));
        }
    }
    library, error := open_vst3(tprint("%/FaustJit.vst3", here()));
    defer close(*library);
    expect_equal(error, "");
    if error || !library.classes.count return;
    plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    if plugin_error return;
    for plugin.params if it.id == 2 {
        expect(it.step_count == 0 && it.default_normalized == 1, tprint("VST3 Tone: %", it));
    }
    half := normalized_to_plain(plugin, 2, 0.5);
    expect(abs(half - 2000) < 1.0e-9, tprint("VST3: Tone at normalized 0.5 is % Hz", half));
    drive := normalized_to_plain(plugin, 1, 0.5);      // Drive, 0 to 36 dB with no scale: linear
    expect(abs(drive - 18) < 1.0e-12, tprint("VST3: Drive at normalized 0.5 is % dB", drive));
}
