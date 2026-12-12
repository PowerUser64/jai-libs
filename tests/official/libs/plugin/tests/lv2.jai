// Gain.lv2 through the library's own test host (audio-plugin/host), in this process and with no window.
#import "Basic";
#import "Math";
#import "audio-plugin/host";
#import "Extensions/Testing";
#load "../signals.jai";

open :: () -> Lv2_Library {
    library, error := open_lv2(bundle("Gain.lv2"));
    require(error == "", error);
    return library;
}

describes_its_ports :: (t: *Test) {
    library := open();
    expect_equal(library.uri, "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain");
    expect_equal(library.binary, "Gain.so");
    require(library.ports.count == 5, "there aren't five ports");
    expect_equal(library.ports[0].symbol, "in_1");
    expect_equal(library.ports[3].symbol, "out_2");
    gain := find_port(*library, "gain_db");
    require(gain != null, "there's no port gain_db");
    expect(gain.control && gain.input, "gain_db isn't a control input");
    expect_equal(gain.min, -60.0);
    expect_equal(gain.max, 24.0);
    expect_equal(gain.default_value, 0.0);
    close(*library);
} @test

changes_the_level_over_a_split_run :: (t: *Test) {
    library := open();
    plugin, error := create_lv2_plugin(*library, 48000, max_frames = 64);
    require(error == "", error);
    input := ramp(300);
    left := NewArray(300, float);
    right := NewArray(300, float);
    process(plugin, .[input, input], .[left, right]);
    expect_equal(off_by(input, left, 1), 0.0);
    set_control(plugin, "gain_db", -6.0206);
    process(plugin, .[input, input], .[left, right]);
    expect_near(off_by(input, left, HALF), 0.0, 1.0e-6);
    expect_near(off_by(input, right, HALF), 0.0, 1.0e-6);
    close(*plugin);
    close(*library);
} @test
