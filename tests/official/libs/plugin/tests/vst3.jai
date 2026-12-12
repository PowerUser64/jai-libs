// Gain.vst3 through the library's own test host (audio-plugin/host), in this process and with no window.
#import "Basic";
#import "Math";
#import "vst3";
#import "audio-plugin/host";
#import "Extensions/Testing";
#load "../signals.jai";

CLASS :: "A1D5BA925E9A346BFD130A1C4B02CD85";        // four FNV-1a hashes of the plugin's id
MINUS_6_DB :: 0.6426119047619048;                   // (60 - 6.0206) / 84

open :: (library: *Vst3_Library) -> Vst3_Instance {
    opened, error := open_vst3(bundle("Gain.vst3"));
    require(error == "", error);
    library.* = opened;
    id, ok := tuid_from_text(CLASS);
    require(ok, "the class id isn't one");
    plugin, plugin_error := create_plugin(library, id, 48000, 512);
    require(plugin_error == "", plugin_error);
    return plugin;
}

lists_the_class :: (t: *Test) {
    library, error := open_vst3(bundle("Gain.vst3"));
    require(error == "", error);
    require(library.classes.count == 1, "there isn't one class");
    c := library.classes[0];
    expect_equal(tuid_to_text(c.cid), CLASS);
    expect_equal(c.name, "Jai Gain");
    expect_equal(c.vendor, "jai-libs");
    expect_equal(c.subcategories, "Fx|Tools|Stereo");
    close(*library);
} @test

describes_its_parameter :: (t: *Test) {
    library: Vst3_Library;
    plugin := open(*library);
    require(plugin.params.count == 1, "there isn't one parameter");
    p := plugin.params[0];
    expect_equal(p.id, PARAM);
    expect_equal(p.title, "Gain");
    expect_equal(p.units, "dB");
    expect_equal(p.flags, 1);       // can be automated, and nothing else
    expect_near(p.default_normalized, 60.0 / 84.0, 1.0e-12);
    expect_near(normalized_to_plain(plugin, PARAM, MINUS_6_DB), -6.0206, 1.0e-9);
    text, ok := value_to_text(plugin, PARAM, MINUS_6_DB);
    expect(ok, "no text for a value");
    expect_equal(text, "-6.02 dB");
    close(*plugin);
    close(*library);
} @test

changes_the_level :: (t: *Test) {
    library: Vst3_Library;
    plugin := open(*library);
    input := ramp(256);
    left := NewArray(256, float);
    right := NewArray(256, float);
    expect(process(plugin, .[input, input], .[left, right]), "process failed");
    expect_equal(off_by(input, left, 1), 0.0);
    set_param(plugin, PARAM, MINUS_6_DB);
    expect(process(plugin, .[input, input], .[left, right]), "process failed");
    expect_near(off_by(input, left, HALF), 0.0, 1.0e-6);
    expect_near(off_by(input, right, HALF), 0.0, 1.0e-6);
    close(*plugin);
    close(*library);
} @test

automation_lands_on_its_sample :: (t: *Test) {
    library: Vst3_Library;
    plugin := open(*library);
    input := ramp(512);
    output := NewArray(512, float);
    set_param(plugin, PARAM, MINUS_6_DB, time = 100);
    set_param(plugin, PARAM, 60.0 / 84.0, time = 300);
    expect(process(plugin, .[input, input], .[output, output]), "process failed");
    expect_near(off_by(input, output, 1, 0, 100), 0.0, 1.0e-6);
    expect_near(off_by(input, output, HALF, 100, 300), 0.0, 1.0e-6);
    expect_near(off_by(input, output, 1, 300), 0.0, 1.0e-6);
    close(*plugin);
    close(*library);
} @test

loads_the_same_state_as_clap :: (t: *Test) {
    library: Vst3_Library;
    plugin := open(*library);
    expect(load_state(plugin, STATE_AT_MINUS_12, chunk = 1), "loading failed");
    expect_near(param_normalized(plugin, PARAM), 48.0 / 84.0, 1.0e-12);
    saved, ok := save_state(plugin, chunk = 3);
    expect(ok, "saving failed");
    expect(same_bytes(saved, STATE_AT_MINUS_12), "the bytes aren't the documented ones");
    close(*plugin);
    close(*library);
} @test
