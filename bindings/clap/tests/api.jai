// The hand-written helpers, against values worked out by hand from CLAP's headers.
#import "Basic";
#import "Extensions/Testing";
#import "clap";
C :: #import "clap/c";

version_is_the_pinned_release :: (t: *Test) {
    v := clap_header_version();
    expect_equal(v.major, 1);
    expect_equal(v.minor, 2);
    expect_equal(v.revision, 11);
    expect_equal(CLAP_VERSION_TEXT, tprint("%.%.%", v.major, v.minor, v.revision));
    raw := C.CLAP_VERSION;
    expect(raw.major == 1 && raw.minor == 2 && raw.revision == 11);
} @test

version_compatibility :: (t: *Test) {
    expect(clap_version_is_compatible(.{1, 0, 0}));
    expect(clap_version_is_compatible(.{1, 2, 11}));
    expect(clap_version_is_compatible(.{2, 0, 0}));
    expect(!clap_version_is_compatible(.{0, 26, 0}));

    expect(clap_version_older_than(.{1, 2, 10}, 1, 2, 11));
    expect(clap_version_older_than(.{1, 1, 99}, 1, 2, 0));
    expect(clap_version_older_than(.{0, 99, 99}, 1, 0, 0));
    expect(!clap_version_older_than(.{1, 2, 11}, 1, 2, 11));
    expect(!clap_version_older_than(.{1, 3, 0}, 1, 2, 11));
    expect(!clap_version_older_than(.{2, 0, 0}, 1, 9, 9));
} @test

string_ids_are_zero_terminated_text :: (t: *Test) {
    // Values copied by hand from ext/params.h, factory/plugin-factory.h and plugin-features.h.
    expect_equal(C.CLAP_EXT_PARAMS, "clap.params");
    expect_equal(C.CLAP_EXT_AUDIO_PORTS, "clap.audio-ports");
    expect_equal(C.CLAP_EXT_STATE, "clap.state");
    expect_equal(C.CLAP_EXT_NOTE_PORTS, "clap.note-ports");
    expect_equal(C.CLAP_PLUGIN_FACTORY_ID, "clap.plugin-factory");
    expect_equal(C.CLAP_PLUGIN_FEATURE_AUDIO_EFFECT, "audio-effect");
    // A string literal's bytes end in a zero, which is what lets `.data` pass as a C string.
    expect_equal(C.CLAP_EXT_PARAMS.data[C.CLAP_EXT_PARAMS.count], 0);
    expect(clap_id_is(C.CLAP_EXT_PARAMS.data, "clap.params"));
} @test

comparing_c_strings :: (t: *Test) {
    expect(clap_id_is("clap.state".data, C.CLAP_EXT_STATE));
    expect(!clap_id_is("clap.state-context/2".data, C.CLAP_EXT_STATE));   // longer
    expect(!clap_id_is("clap.stat".data, C.CLAP_EXT_STATE));              // shorter
    expect(!clap_id_is(null, C.CLAP_EXT_STATE));
    zero: u8;
    expect(clap_id_is(*zero, ""));
    expect(!clap_id_is(*zero, "x"));
    expect_equal(clap_string(null), "");
    expect_equal(clap_string("Gain".data), "Gain");
    copy := clap_string_copy("dB".data);
    defer free(copy);
    expect_equal(copy, "dB");
} @test

writing_fixed_size_names :: (t: *Test) {
    info: C.clap_param_info;
    expect(clap_write_string(info.name, "Gain"));
    expect_equal(to_string(info.name.data), "Gain");
    expect_equal(info.name.count, C.CLAP.CLAP_NAME_SIZE);

    small: [6] u8;
    expect(clap_write_string(small, "abcde"));
    expect_equal(to_string(small.data), "abcde");
    expect(!clap_write_string(small, "abcdefgh"));
    expect_equal(to_string(small.data), "abcde");
    // "aé€" is 1 + 2 + 3 bytes: five bytes of room keep "aé" whole rather than half of the euro sign.
    expect(!clap_write_string(small, "aé€"));
    expect_equal(to_string(small.data), "aé");
    empty: [0] u8;
    expect(clap_write_string(empty, ""));
    expect(!clap_write_string(empty, "x"));
} @test

pixel_events :: (t: *Test) {
    // sizeof(clap_embedded_hardware_event_pixels_t) + n * sizeof(clap_color_t), from the macro.
    base := size_of(C.clap_embedded_hardware_event_pixels);
    expect_equal(clap_embedded_hardware_pixels_size(0), cast(u32) base);
    expect_equal(clap_embedded_hardware_pixels_size(3), cast(u32) (base + 12));
    storage: [64] u8 #align 8;
    event := cast(*C.clap_embedded_hardware_event_pixels) storage.data;
    expect_equal(cast(*u8) clap_embedded_hardware_pixels_colors(event), storage.data + base);
} @test
