// Latency reporting, in the core and in every format, on tests/latency/delay.jai: a pure delay of
// floor(sample_rate / 1000) samples, which it also reports. The values are known independently: 48 at 48 kHz and
// 44 at 44.1 kHz (44.1 rounded down), and in each format an impulse must come out exactly that many samples late.
// The gain example has no `latency` procedure, so it must still report none.
//
// The format checks run from tests/clap.jai's one test, so that no plugin is built twice at once.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "vst3";
#import "audio-plugin/host";
Latency_Core :: #import "audio-plugin";

// The core alone: what a plugin reports before activation, at activation, and that it holds until the next.
Lagging :: struct {
    INFO :: Latency_Core.Plugin_Info.{id = "org.jai-libs.test.lagging", name = "Lagging", vendor = "jai-libs"};
    calls: int;
    latency :: (l: *Lagging, sample_rate: float64) -> int { l.calls += 1; return cast(int) (sample_rate / 100); }
    process :: (l: *Lagging, block: *Latency_Core.Process_Block) {}
}

Prompt :: struct {
    INFO :: Latency_Core.Plugin_Info.{id = "org.jai-libs.test.prompt", name = "Prompt", vendor = "jai-libs"};
    process :: (p: *Prompt, block: *Latency_Core.Process_Block) {}
}

the_core_reports_latency_from_the_plugin :: (t: *Test) {
    class := Latency_Core.make_plugin_class(Lagging);
    instance := Latency_Core.create_instance(*class);
    defer Latency_Core.destroy_instance(instance);
    lagging := cast(*Lagging) instance.user;
    expect_equal(Latency_Core.plugin_latency(instance, 96000), 960);      // asked before activation, at the host's rate
    Latency_Core.activate(instance, 48000, 256);
    expect_equal(instance.latency, 480);
    calls := lagging.calls;
    // While active, the rate passed is ignored: it's the value from activation, and the plugin isn't asked again.
    expect_equal(Latency_Core.plugin_latency(instance, 96000), 480);
    expect_equal(lagging.calls, calls);
    Latency_Core.deactivate(instance);
    Latency_Core.activate(instance, 44100, 256);
    expect_equal(Latency_Core.plugin_latency(instance, 0), 441);

    plain := Latency_Core.make_plugin_class(Prompt);
    expect(plain.latency == null);
    other := Latency_Core.create_instance(*plain);
    defer Latency_Core.destroy_instance(other);
    expect_equal(Latency_Core.plugin_latency(other, 48000), 0);
    Latency_Core.activate(other, 48000, 256);
    expect_equal(Latency_Core.plugin_latency(other, 48000), 0);
} @test

latency_checks :: () {
    clap_reports_latency();
    vst3_reports_latency();
    vst2_reports_latency();
    #if OS == .MACOS au_reports_latency();
}

delay_clap_path :: () -> string { return build("tests/latency/build.jai", "tests/latency/Delay.clap"); }

// Where an impulse at sample 10 comes out, in output from `run`, or -1 if nowhere. Any other nonzero sample fails.
IMPULSE_AT :: 10;
impulse_lands_at :: (out: [] float) -> int {
    at := -1;
    for out {
        if it == 0 continue;
        if it == 1 && at < 0 { at = it_index; continue; }
        return -2;
    }
    return at;
}

impulse :: (frames: int) -> [2] [] float {
    result: [2] [] float;
    for * result {
        it.* = NewArray(frames, float,, temp);
        it.*[IMPULSE_AT] = 1;
    }
    return result;
}

clap_reports_latency :: () {
    library, error := open_clap(delay_clap_path());
    defer close(*library);
    assert(error == "", "%", error);
    for rate: float64.[48000, 44100] {
        plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.delay", rate, 256);
        defer close(*plugin);
        assert(plugin_error == "", "%", plugin_error);
        latency, ok := latency(plugin);
        expect(ok, "Delay.clap has no latency extension");
        expected := ifx rate == 48000 then 48 else 44;
        expect_equal(latency, expected);
        input := impulse(256);
        output: [2] [] float;
        for * output it.* = NewArray(256, float,, temp);
        expect(process(plugin, input, output));
        expect_equal(impulse_lands_at(output[0]), IMPULSE_AT + expected);
        expect_equal(impulse_lands_at(output[1]), IMPULSE_AT + expected);
    }

    // A plugin with no latency procedure offers no extension.
    gain: Clap_Library;
    plugin := open_gain(*gain);
    defer { close(*plugin); close(*gain); }
    _, has := latency(plugin);
    expect(!has, "the gain example offers a latency extension it doesn't need");
}

vst3_reports_latency :: () {
    library, error := open_vst3(vst3_beside(delay_clap_path()));
    defer close(*library);
    assert(error == "", "%", error);
    assert(library.classes.count == 1);
    for rate: float64.[48000, 44100] {
        plugin, plugin_error := create_plugin(*library, library.classes[0].cid, rate, 256);
        defer close(*plugin);
        assert(plugin_error == "", "%", plugin_error);
        expected := ifx rate == 48000 then 48 else 44;
        expect_equal(latency(plugin), expected);
        input := impulse(256);
        output: [2] [] float;
        for * output it.* = NewArray(256, float,, temp);
        expect(process(plugin, input, output));
        expect_equal(impulse_lands_at(output[0]), IMPULSE_AT + expected);
        expect_equal(impulse_lands_at(output[1]), IMPULSE_AT + expected);
    }

    gain: Vst3_Library;
    plugin := vst3_open_gain(*gain);
    defer { close(*plugin); close(*gain); }
    expect_equal(latency(plugin), 0);
}

vst2_reports_latency :: () {
    delay_clap_path();
    for rate: float64.[48000, 44100] {
        library, error := open_vst2(tprint("%../tests/latency/Delay%", #filepath, VST2_SUFFIX));
        defer close(*library);
        assert(error == "", "%", error);
        plugin, plugin_error := create_vst2_plugin(*library, rate, 256);
        defer close(*plugin);
        assert(plugin_error == "", "%", plugin_error);
        expected := ifx rate == 48000 then 48 else 44;
        expect_equal(latency(plugin), expected);
        input := impulse(256);
        output: [2] [] float;
        for * output it.* = NewArray(256, float,, temp);
        expect(process(plugin, input, output));
        expect_equal(impulse_lands_at(output[0]), IMPULSE_AT + expected);
        expect_equal(impulse_lands_at(output[1]), IMPULSE_AT + expected);
    }

    gain: Vst2_Library;
    plugin := open_vst2_plugin(*gain, gain_vst2_path());
    defer { close(*plugin); close(*gain); }
    expect_equal(latency(plugin), 0);
}

#if OS == .MACOS {
au_reports_latency :: () {
    path := au_build("tests/latency/build.jai", "tests/latency/Delay.component");
    for rate: float64.[48000, 44100] {
        unit, error := open_au(path, rate, 256);
        defer close(*unit);
        assert(error == "", "%", error);
        expected := ifx rate == 48000 then 48 else 44;
        seconds, status := latency(unit);
        expect_equal(status, 0);
        // Seconds, so compare in samples: exact up to the division's rounding.
        expect(abs(seconds * rate - expected) < 1.0e-9, tprint("AU latency % s at % Hz, not % samples", seconds, rate, expected));
        input := impulse(256);
        output: [2] [] float;
        for * output it.* = NewArray(256, float,, temp);
        expect_equal(process(unit, input, output), 0);
        expect_equal(impulse_lands_at(output[0]), IMPULSE_AT + expected);
        expect_equal(impulse_lands_at(output[1]), IMPULSE_AT + expected);
    }

    gain := au_open_gain();
    defer close(*gain);
    seconds, status := latency(gain);
    expect(status == 0 && seconds == 0);
}
}
