// The denoise example, built with its build script and driven through libs/audio-plugin's test host in every format
// (CLAP, VST3, VST 2, and the Audio Unit on macOS), against values known without the plugin:
//
// - the latency it reports is bindings/rnnoise's RNNOISE_STREAM_LATENCY, 1440 samples, at 48 kHz, and 0 at 44.1 kHz;
// - at 48 kHz with Mix at 100%, each channel's output is bindings/rnnoise's own streaming `denoise`, run here on the
//   same input, sample for sample, in blocks of several sizes; and RNNoise's output itself is checked against
//   upstream's rnnoise_demo by bindings/rnnoise's tests;
// - at Mix 0% the output is the input exactly, 1440 samples later, which is the latency the host was told;
// - at 44.1 kHz the output is the input, unchanged;
// - silence stays exactly silent.
//
// Mutation: a default Mix of 99% instead of 100% makes every 48 kHz comparison fail.
#import "Basic";
#import "Math";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin/host";
#import "vst3";
#import "rnnoise";

ID :: "org.jai-libs.audio-plugin.denoise";
MIX :: 1;
FRAMES :: 48000;

#if OS == .WINDOWS VST2_SUFFIX :: ".dll";
else #if OS == .MACOS VST2_SUFFIX :: ".vst";
else VST2_SUFFIX :: ".so";

denoise_plugin :: (t: *Test) {
    build();
    clap_checks();
    vst3_checks();
    vst2_checks();
    #if OS == .MACOS au_checks();
} @test

#scope_file

here :: () -> string {
    return tprint("%..", #filepath);
}

build :: () {
    root := tprint("%/../..", here()); // libs/audio-plugin
    result, out, err := run_command("jaic", "examples/denoise/build.jai", "-import_dir", "..", working_directory = root, capture_and_return_output = true,, temp);
    assert(result.exit_code == 0, "building the example failed:\n%\n%", out, err);
}

// Stereo input: a buzzing voice-like signal in noise on the left, other noise alone on the right.
input :: () -> [2][] float {
    result: [2][] float;
    for *result it.* = NewArray(FRAMES, float,, temp);
    x: u64 = 12345;
    phase: float64;
    for i: 0..FRAMES - 1 {
        x = x * 6364136223846793005 + 1442695040888963407;
        n1 := (cast(float) (x >> 40) / cast(float) (1 << 24)) - 0.5;
        x = x * 6364136223846793005 + 1442695040888963407;
        n2 := (cast(float) (x >> 40) / cast(float) (1 << 24)) - 0.5;
        phase += 130.0 / 48000;
        if phase >= 1 phase -= 1;
        buzz := cast(float) ((phase - 0.5) * (1 - phase) * 0.8 * sin(PI64 * i / 12000.0) * sin(PI64 * i / 12000.0));
        result[0][i] = buzz + 0.05 * n1;
        result[1][i] = 0.1 * n2;
    }
    return result;
}

// What the plugin should give at Mix 100%: bindings/rnnoise's streaming form on each channel.
expected :: (in: [2][] float) -> [2][] float {
    result: [2][] float;
    for c: 0..1 {
        result[c] = NewArray(FRAMES, float,, temp);
        d, error := open_rnnoise();
        assert(error == "", "%", error);
        denoise(*d, result[c], in[c]);
        close(*d);
    }
    return result;
}

// -1 if `got` is `want` exactly; otherwise the first sample that differs.
first_difference :: (got: [] float, want: [] float) -> int {
    for got if it != want[it_index] return it_index;
    return -1;
}

expect_same :: (got: [2][] float, want: [2][] float, what: string) {
    for c: 0..1 {
        at := first_difference(got[c], want[c]);
        expect(at < 0, tprint("%: channel % differs first at sample % (% against %)", what, c, at, got[c][max(at, 0)], want[c][max(at, 0)]));
    }
}

delayed :: (in: [2][] float, by: int) -> [2][] float {
    result: [2][] float;
    for c: 0..1 {
        result[c] = NewArray(FRAMES, float,, temp);
        for i: by..FRAMES - 1 result[c][i] = in[c][i - by];
    }
    return result;
}

outputs :: () -> [2][] float {
    result: [2][] float;
    for *result it.* = NewArray(FRAMES, float,, temp);
    return result;
}

// Where each block starts, and how long it is, for blocks of `sizes`, cycled, over FRAMES frames.
Block :: struct {
    at: int;
    n: int;
}

blocks :: (sizes: [] int) -> [] Block {
    result: [..] Block;
    result.allocator = temp;
    at := 0;
    while at < FRAMES {
        n := min(sizes[result.count % sizes.count], FRAMES - at);
        array_add(*result, .{ at, n });
        at += n;
    }
    return result;
}

view :: (x: [2][] float, at: int, n: int) -> [2][] float {
    return .[array_view(x[0], at, n), array_view(x[1], at, n)];
}

clap_checks :: () {
    library, error := open_clap(tprint("%/Denoise.clap", here()));
    assert(error == "", "%", error);
    defer close(*library);
    in := input();
    want := expected(in);
    silence := outputs();

    for sizes: [] int.[.[512], .[480], .[1, 100, 333, 1024]] {
        plugin, plugin_error := create_plugin(*library, ID, 48000, 1024);
        assert(plugin_error == "", "%", plugin_error);
        defer close(*plugin);
        reported, has := latency(plugin);
        expect(has, "Denoise.clap offers no latency extension");
        expect_equal(reported, RNNOISE_STREAM_LATENCY);
        out := outputs();
        for b: blocks(sizes) assert(process(plugin, view(in, b.at, b.n), view(out, b.at, b.n)));
        expect_same(out, want, tprint("CLAP at 48 kHz in blocks of %", sizes));
    }

    // Mix 0%: the input, delayed by exactly the latency reported.
    {
        plugin, plugin_error := create_plugin(*library, ID, 48000, 512);
        assert(plugin_error == "", "%", plugin_error);
        defer close(*plugin);
        set_param(plugin, MIX, 0);
        out := outputs();
        for b: blocks(.[512]) {
            assert(process(plugin, view(in, b.at, b.n), view(out, b.at, b.n)));
        }
        expect_same(out, delayed(in, RNNOISE_STREAM_LATENCY), "CLAP at Mix 0%");

        // Silence in, silence out, after the delay line has emptied.
        out = outputs();
        for b: blocks(.[512]) {
            assert(process(plugin, view(silence, b.at, b.n), view(out, b.at, b.n)));
        }
        quiet := outputs();
        for c: 0..1 for i : RNNOISE_STREAM_LATENCY..FRAMES - 1 quiet[c][i] = out[c][i];
        expect_same(quiet, silence, "CLAP on silence");
    }

    // At 44.1 kHz: no latency, and the input passes through.
    {
        plugin, plugin_error := create_plugin(*library, ID, 44100, 512);
        assert(plugin_error == "", "%", plugin_error);
        defer close(*plugin);
        reported := latency(plugin);
        expect_equal(reported, 0);
        out := outputs();
        for b: blocks(.[512]) {
            assert(process(plugin, view(in, b.at, b.n), view(out, b.at, b.n)));
        }
        expect_same(out, in, "CLAP at 44.1 kHz");
    }
}

vst3_checks :: () {
    library, error := open_vst3(tprint("%/Denoise.vst3", here()));
    assert(error == "", "%", error);
    defer close(*library);
    assert(library.classes.count == 1);
    in := input();
    want := expected(in);
    for rate: float64.[48000, 44100] {
        plugin, plugin_error := create_plugin(*library, library.classes[0].cid, rate, 512);
        assert(plugin_error == "", "%", plugin_error);
        defer close(*plugin);
        expect_equal(latency(plugin), ifx rate == 48000 then RNNOISE_STREAM_LATENCY else 0);
        out := outputs();
        for b: blocks(.[512]) {
            assert(process(plugin, view(in, b.at, b.n), view(out, b.at, b.n)));
        }
        expect_same(out, ifx rate == 48000 then want else in, tprint("VST3 at % Hz", rate));
    }
}

vst2_checks :: () {
    in := input();
    want := expected(in);
    for rate: float64.[48000, 44100] {
        library, error := open_vst2(tprint("%/Denoise%", here(), VST2_SUFFIX));
        assert(error == "", "%", error);
        defer close(*library);
        plugin, plugin_error := create_vst2_plugin(*library, rate, 512);
        assert(plugin_error == "", "%", plugin_error);
        defer close(*plugin);
        expect_equal(latency(plugin), ifx rate == 48000 then RNNOISE_STREAM_LATENCY else 0);
        out := outputs();
        for b: blocks(.[512]) {
            assert(process(plugin, view(in, b.at, b.n), view(out, b.at, b.n)));
        }
        expect_same(out, ifx rate == 48000 then want else in, tprint("VST 2 at % Hz", rate));
    }
}

#if OS == .MACOS {
    au_checks :: () {
        in := input();
        want := expected(in);
        for rate: float64.[48000, 44100] {
            unit, error := open_au(tprint("%/Denoise.component", here()), rate, 512);
            assert(error == "", "%", error);
            defer close(*unit);
            seconds, status := latency(unit);
            expect_equal(status, 0);
            expected_samples := ifx rate == 48000 then RNNOISE_STREAM_LATENCY else 0;
            expect(abs(seconds * rate - expected_samples) < 1.0e-6, tprint("AU latency % s at % Hz, not % samples", seconds, rate, expected_samples));
            out := outputs();
            for b: blocks(.[512]) {
                expect_equal(process(unit, view(in, b.at, b.n), view(out, b.at, b.n)), 0);
            }
            expect_same(out, ifx rate == 48000 then want else in, tprint("AU at % Hz", rate));
        }
    }
}
