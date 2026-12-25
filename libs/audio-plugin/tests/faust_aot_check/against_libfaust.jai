// The ahead-of-time pipeline against Faust's own run-time compilers: examples/faust_reverb's built Reverb.clap, which
// links the archives tools/faust_aot.jai made, and reverb.dsp compiled now by libfaust (bindings/faust), with its LLVM
// JIT and with its interpreter, render the same input with the same control changes, and must agree sample for
// sample. Needs bindings/faust's archive, which plugins never do: check.jai beside this loads this only if it's there.
// The build makes that program for audio-plugin's tests, and tests/faust_aot.jai runs it:
//   jaic build_new.jai - test audio-plugin only=the_faust_reverb_is_what_libfaust_makes      (from the repository)
//
// Tolerance: TOLERANCE times the output's peak. The same IR compiled by the same LLVM with the same flags could be
// bit-exact, but not across these: the JIT targets this machine's CPU, which may fuse multiply-adds (FMA) where the
// archives, for a generic CPU, don't (on x64; arm64 always has them), and Faust's IR allows LLVM to reassociate, so
// sums inside the network may be ordered differently; and the interpreter evaluates the same expressions in C++
// order. Each differing rounding is under 2^-24 of its value; through a network whose loop gain is under 1 they
// stay at that order, about 1e-7 of the peak. 1e-5 leaves 100 times that, and a broken pipeline is far outside it:
// a control at the wrong offset, a stale archive, or another DSP differ by 1e-2 to 1 of the peak.
#import "Basic";
#import "File";
#import "Math";
#import "Process";
#import "faust";
#import "audio-plugin/host";
#load "../helper/near.jai";

TOLERANCE :: 1.0e-5;
SR :: 48000;
BLOCK :: 512;
FRAMES :: 96 * BLOCK;          // about a second, the control change half way
CHANGE :: 48 * BLOCK;

Setting :: struct { name: string; a: float; b: float; }
// Every control off its default, so a control at the wrong place shows; and changed half way through.
SETTINGS :: Setting.[
    .{"Pre-delay", 33, 71},
    .{"Low crossover", 350, 120},
    .{"Low decay", 4.5, 1.8},
    .{"Mid decay", 1.3, 6},
    .{"HF damping", 3500, 12000},
    .{"Mix", 60, 85},
];

main :: () {
    // libfaust's JIT compiles for the CPU LLVM names, with no list of features. This program died of SIGILL once on a
    // linux-x64 runner, as the Faust JIT example's test had: say what it's about to compile for, before it does.
    print("libfaust compiles for %\n", faust_machine_target());
    #if OS == .LINUX {
        _, cpu := run_command("grep", "-m2", "-E", "^(model name|flags)", "/proc/cpuinfo", capture_and_return_output = true,, temp);
        print("%", cpu);
    }
    root := tprint("%../..", #filepath);
    source, ok := read_entire_file(tprint("%/examples/faust_reverb/reverb.dsp", root));
    if !ok { print("faust_aot_check: can't read reverb.dsp\n"); exit(1); }

    // The input: different noise on each channel, an impulse on the left at 100.
    left, right := NewArray(FRAMES, float), NewArray(FRAMES, float);
    s: u32 = 12345;
    for 0..FRAMES - 1 {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5; left[it] = cast(float) (s / 4294967296.0 - 0.5) * 0.5;
        s ^= s << 13; s ^= s >> 17; s ^= s << 5; right[it] = cast(float) (s / 4294967296.0 - 0.5) * 0.5;
    }
    left[100] = 1;

    plugin_l, plugin_r := render_plugin(tprint("%/examples/faust_reverb/Reverb.clap", root), left, right);
    failed := false;
    for backend: Faust_Backend.[.LLVM, .INTERPRETER] {
        l, r := render_faust(source, backend, left, right);
        peak, worst: float64;
        at := -1;
        for 0..FRAMES - 1 {
            peak = worse(peak, worse(abs(cast(float64) l[it]), abs(cast(float64) r[it])));
            now := worse(worst, worse(abs(cast(float64) plugin_l[it] - l[it]), abs(cast(float64) plugin_r[it] - r[it])));
            if now > worst at = it;
            worst = now;
        }
        good := below(worst, TOLERANCE * peak);
        print("faust_aot_check: Reverb.clap against libfaust's %: largest difference % at sample % (% of the peak %): %\n",
              backend, formatFloat(worst, mode = .SCIENTIFIC), at, formatFloat(worst / peak, mode = .SCIENTIFIC), peak, ifx good then "ok" else "FAILED");
        if !good failed = true;
    }
    if failed exit(1);
}

render_plugin :: (path: string, left: [] float, right: [] float) -> [] float, [] float {
    library, error := open_clap(path);
    if error { print("faust_aot_check: %; build examples/faust_reverb first\n", error); exit(1); }
    plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.faust-reverb", SR, BLOCK);
    if plugin_error { print("faust_aot_check: %\n", plugin_error); exit(1); }
    ol, or := NewArray(FRAMES, float), NewArray(FRAMES, float);
    for 0..FRAMES / BLOCK - 1 {
        at := it * BLOCK;
        if at == 0 || at == CHANGE for SETTINGS {
            i := find_param(plugin, it.name);
            if i < 0 { print("faust_aot_check: the plugin has no %\n", it.name); exit(1); }
            set_param(plugin, plugin.params[i].id, ifx at == 0 then it.a else it.b);
        }
        ok := process(plugin, .[array_view(left, at, BLOCK), array_view(right, at, BLOCK)], .[array_view(ol, at, BLOCK), array_view(or, at, BLOCK)]);
        if !ok { print("faust_aot_check: the plugin's process failed\n"); exit(1); }
    }
    close(*plugin);
    close(*library);
    return ol, or;
}

render_faust :: (source: string, backend: Faust_Backend, left: [] float, right: [] float) -> [] float, [] float {
    // The name and -cn as tools/faust_aot.jai gives them, so it's the same program.
    dsp, error := compile_dsp(source, SR, options = .["-cn", "reverb"], name = "reverb", backend = backend);
    if error { print("faust_aot_check: libfaust: %\n", error); exit(1); }
    ol, or := NewArray(FRAMES, float), NewArray(FRAMES, float);
    for 0..FRAMES / BLOCK - 1 {
        at := it * BLOCK;
        if at == 0 || at == CHANGE for SETTINGS {
            if !set_param(*dsp, it.name, ifx at == 0 then it.a else it.b) { print("faust_aot_check: reverb.dsp has no %\n", it.name); exit(1); }
        }
        ok := compute(*dsp, .[array_view(left, at, BLOCK), array_view(right, at, BLOCK)], .[array_view(ol, at, BLOCK), array_view(or, at, BLOCK)]);
        if !ok { print("faust_aot_check: compute failed\n"); exit(1); }
    }
    close(*dsp);
    return ol, or;
}
