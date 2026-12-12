// Gain.lv2 through the library's own test host (audio-plugin/host), in this process and with no window.
#import "Basic";
#import "Math";
#import "lv2";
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

// LV2's control ports have no sample offsets: a change is for the next run, from its first sample to its last, also when the adapter
// splits the run. The one before is as it was.
each_change_lands_on_its_run :: (t: *Test) {
    library := open();
    plugin, error := create_lv2_plugin(*library, 48000, max_frames = 64);
    require(error == "", error);
    input := ramp(300);
    output := NewArray(300, float);
    STEPS    :: float64.[0, -6.0206, -6.0206, 0, -60];
    EXPECTED :: float64.[1, HALF, HALF, 1, 0.001];
    for STEPS {
        set_control(plugin, "gain_db", it);
        process(plugin, .[input, input], .[output, output]);
        expect_near(off_by(input, output, EXPECTED[it_index], 0, 1), 0.0, 1.0e-6);
        expect_near(off_by(input, output, EXPECTED[it_index]), 0.0, 1.0e-6);
    }
    close(*plugin);
    close(*library);
} @test

saves_and_loads_the_same_state_as_clap :: (t: *Test) {
    library := open();
    plugin, error := create_lv2_plugin(*library, 48000, max_frames = 64);
    require(error == "", error);
    require(library.descriptor.extension_data(Lv2.STATE__interface.data) != null, "there's no state:interface");
    input := ramp(64);
    output := NewArray(64, float);
    set_control(plugin, "gain_db", -12);
    process(plugin, .[input, input], .[output, output]);
    bytes, key, type, status := save_lv2_state(plugin);
    expect_equal(status, Lv2.State_Status.SUCCESS);
    expect_equal(key, "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain#state");
    expect_equal(type, Lv2.ATOM__Chunk);
    expect(same_bytes(bytes, STATE_AT_MINUS_12), "the bytes aren't the documented ones");

    // Into another instance, whose port stays at its default: the state's value is what plays.
    other, other_error := create_lv2_plugin(*library, 48000, max_frames = 64);
    require(other_error == "", other_error);
    expect_equal(restore_lv2_state(other, STATE_AT_MINUS_12, "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain#state", Lv2.ATOM__Chunk), Lv2.State_Status.SUCCESS);
    process(other, .[input, input], .[output, output]);
    expect_near(off_by(input, output, 0.25118864315), 0.0, 1.0e-6);     // 10^(-12/20)
    expect(restore_lv2_state(other, .[], "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain#state", Lv2.ATOM__Chunk) != .SUCCESS, "an empty state was taken");
    close(*other);
    close(*plugin);
    close(*library);
} @test
