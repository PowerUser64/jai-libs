// Gain.clap through the library's own test host (audio-plugin/host), in this process and with no window.
#import "Basic";
#import "Math";
#import "audio-plugin/host";
#import "Extensions/Testing";
AP :: #import "audio-plugin";
#load "../signals.jai";

open :: (library: *Clap_Library) -> Clap_Instance {
    opened, error := open_clap(bundle("Gain.clap"));
    require(error == "", error);
    library.* = opened;
    plugin, plugin_error := create_plugin(library, "org.jai-libs.audio-plugin.gain", 48000, 512);
    require(plugin_error == "", plugin_error);
    return plugin;
}

lists_the_plugin :: (t: *Test) {
    library, error := open_clap(bundle("Gain.clap"));
    require(error == "", error);
    expect_equal(library.plugins.count, 1);
    require(library.plugins.count == 1, "there isn't one plugin");
    p := library.plugins[0];
    expect_equal(p.id, "org.jai-libs.audio-plugin.gain");
    expect_equal(p.name, "Jai Gain");
    expect_equal(p.vendor, "jai-libs");
    expect_equal(p.features.count, 3);
    close(*library);
} @test

describes_its_parameter :: (t: *Test) {
    library: Clap_Library;
    plugin := open(*library);
    expect_equal(plugin.input_channels, 2);
    expect_equal(plugin.output_channels, 2);
    require(plugin.params.count == 1, "there isn't one parameter");
    p := plugin.params[0];
    expect_equal(p.id, PARAM);
    expect_equal(p.name, "Gain");
    expect_equal(p.min, -60.0);
    expect_equal(p.max, 24.0);
    expect_equal(p.default_value, 0.0);
    expect_equal(p.flags, 32);      // automatable, and nothing else
    text, ok := value_to_text(plugin, PARAM, -6.0206);
    expect(ok, "no text for a value");
    expect_equal(text, "-6.02 dB");
    close(*plugin);
    close(*library);
} @test

changes_the_level :: (t: *Test) {
    library: Clap_Library;
    plugin := open(*library);
    input := ramp(256);
    left := NewArray(256, float);
    right := NewArray(256, float);
    expect(process(plugin, .[input, input], .[left, right]), "process failed");
    expect_equal(off_by(input, left, 1), 0.0);
    set_param(plugin, PARAM, -6.0206);
    expect(process(plugin, .[input, input], .[left, right]), "process failed");
    expect_near(off_by(input, left, HALF), 0.0, 1.0e-6);
    expect_near(off_by(input, right, HALF), 0.0, 1.0e-6);
    close(*plugin);
    close(*library);
} @test

automation_lands_on_its_sample :: (t: *Test) {
    library: Clap_Library;
    plugin := open(*library);
    input := ramp(512);
    output := NewArray(512, float);
    set_param(plugin, PARAM, -6.0206, time = 100);
    set_param(plugin, PARAM, 0, time = 300);
    expect(process(plugin, .[input, input], .[output, output]), "process failed");
    expect_near(off_by(input, output, 1, 0, 100), 0.0, 1.0e-6);
    expect_near(off_by(input, output, HALF, 100, 300), 0.0, 1.0e-6);
    expect_near(off_by(input, output, 1, 300), 0.0, 1.0e-6);
    close(*plugin);
    close(*library);
} @test

saves_and_loads_its_state :: (t: *Test) {
    library: Clap_Library;
    plugin := open(*library);
    frame: [1] float;
    set_param(plugin, PARAM, -12);
    process(plugin, .[frame, frame], .[frame, frame], 1);
    saved, ok := save_state(plugin, chunk = 3);     // a stream that takes three bytes at a time
    expect(ok, "saving failed");
    expect(same_bytes(saved, STATE_AT_MINUS_12), "the bytes aren't the documented ones");
    set_param(plugin, PARAM, 6);
    process(plugin, .[frame, frame], .[frame, frame], 1);
    expect(load_state(plugin, STATE_AT_MINUS_12, chunk = 1), "loading failed");
    expect_equal(param_value(plugin, PARAM), -12.0);
    expect(!load_state(plugin, .[]), "an empty state was taken");
    expect_equal(param_value(plugin, PARAM), -12.0);
    close(*plugin);
    close(*library);
} @test

// The library is optimized: this shows whether setting the CPU's mode survives that.
denormals_come_out_as_zeros :: (t: *Test) {
    library: Clap_Library;
    plugin := open(*library);
    bits: u32 = 0x0000_1000;        // a denormal, about 5.7e-42
    input := NewArray(64, float);
    for * input it.* = (cast(*float) *bits).*;
    output := NewArray(64, float);
    before := AP.float_mode();
    expect(process(plugin, .[input, input], .[output, output]), "process failed");
    expect_equal(AP.float_mode() & AP.AUDIO_FLOAT_FLAGS, before & AP.AUDIO_FLOAT_FLAGS);
    zeros := 0;
    for output if it == 0 zeros += 1;
    expect_equal(zeros, 64);
    close(*plugin);
    close(*library);
} @test
