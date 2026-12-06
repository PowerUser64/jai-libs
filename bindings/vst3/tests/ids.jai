// Interface IDs: their bytes on each platform, their text form, and the helpers that compare them.
#import "Extensions/Testing";
#import "vst3";

// Words as the SDK declares them (DECLARE_CLASS_IID in pluginterfaces/), and as moduleinfo.json writes them.
KNOWN :: struct {
    id: Tuid;
    text: string;
}

ids_have_the_sdks_values :: (t: *Test) {
    cases :: KNOWN.[
        .{ Vst3.FUnknown_iid, "0000000000000000C000000000000046" },
        .{ Vst3.IPluginFactory_iid, "7A4D811C52114A1FAED9D2EE0B43BF9F" },
        .{ Vst3.IComponent_iid, "E831FF31F2D54301928EBBEE25697802" },
        .{ Vst3.IAudioProcessor_iid, "42043F99B7DA453CA569E79D9AAEC33D" },
        .{ Vst3.IEditController_iid, "DCD7BBE37742448DA874AACC979C759E" },
    ];
    for cases expect_equal(tuid_to_text(it.id), it.text);
} @test

bytes_are_in_this_platforms_order :: (t: *Test) {
    // {7A4D811C-5211-4A1F-AED9-D2EE0B43BF9F}: COM stores the first three groups little-endian; VST3 elsewhere doesn't.
    #if OS == .WINDOWS want := u8.[0x1C, 0x81, 0x4D, 0x7A, 0x11, 0x52, 0x1F, 0x4A, 0xAE, 0xD9, 0xD2, 0xEE, 0x0B, 0x43, 0xBF, 0x9F];
    else want := u8.[0x7A, 0x4D, 0x81, 0x1C, 0x52, 0x11, 0x4A, 0x1F, 0xAE, 0xD9, 0xD2, 0xEE, 0x0B, 0x43, 0xBF, 0x9F];
    id := Vst3.IPluginFactory_iid;
    for want expect_equal(id[it_index], it);
    // IUnknown is {00000000-0000-0000-C000-000000000046} on Windows too.
    unknown := Vst3.FUnknown_iid;
    expect_equal(unknown[8], 0xC0);
    expect_equal(unknown[15], 0x46);
} @test

make_tuid_matches_the_header :: (t: *Test) {
    expect(tuid_equal(make_tuid(0x7A4D811C, 0x52114A1F, 0xAED9D2EE, 0x0B43BF9F), Vst3.IPluginFactory_iid));
    expect(!tuid_equal(make_tuid(0x7A4D811C, 0x52114A1F, 0xAED9D2EE, 0x0B43BF9E), Vst3.IPluginFactory_iid));
    AT_COMPILE_TIME :: #run make_tuid(0xE831FF31, 0xF2D54301, 0x928EBBEE, 0x25697802);
    expect(tuid_equal(AT_COMPILE_TIME, Vst3.IComponent_iid));
    words := tuid_words(Vst3.IComponent_iid);
    expect_equal(words[0], 0xE831FF31);
    expect_equal(words[1], 0xF2D54301);
    expect_equal(words[2], 0x928EBBEE);
    expect_equal(words[3], 0x25697802);
} @test

text_round_trips :: (t: *Test) {
    id, ok := tuid_from_text("dcd7bbe37742448da874aacc979c759e");
    expect(ok);
    expect(tuid_equal(id, Vst3.IEditController_iid));
    expect_equal(tuid_to_text(id), "DCD7BBE37742448DA874AACC979C759E");
    _, ok = tuid_from_text("DCD7BBE37742448DA874AACC979C759"); // 31 digits
    expect(!ok);
    _, ok = tuid_from_text("DCD7BBE37742448DA874AACC979C759G"); // not hex
    expect(!ok);
    _, ok = tuid_from_text("");
    expect(!ok);
} @test

iid_of_names_the_header_constant :: (t: *Test) {
    expect(tuid_equal(iid_of(Vst3.IAudioProcessor), Vst3.IAudioProcessor_iid));
    expect(tuid_equal(iid_of(Vst3.Linux_IRunLoop), Vst3.Linux_IRunLoop_iid));
    expect(!tuid_equal(iid_of(Vst3.IComponent), Vst3.IAudioProcessor_iid));
} @test

tuid_equal_takes_pointers :: (t: *Test) {
    id := Vst3.IComponent_iid;
    expect(tuid_equal(*id, Vst3.IComponent_iid));
    expect(!tuid_equal(*id, Vst3.FUnknown_iid));
    expect(tuid_equal(id.data, Vst3.IComponent_iid)); // a FIDString, as createInstance gets it
    expect(!tuid_equal(cast(*Tuid) null, Vst3.IComponent_iid));
    expect(!tuid_equal(cast(*u8) null, Vst3.IComponent_iid));
} @test

result_codes_are_this_platforms :: (t: *Test) {
    #if OS == .WINDOWS {
        expect_equal(cast,no_check(u32) Vst3.kNoInterface, 0x80004002); // E_NOINTERFACE
        expect_equal(cast,no_check(u32) Vst3.kNotImplemented, 0x80004001); // E_NOTIMPL
        expect_equal(cast,no_check(u32) Vst3.kInvalidArgument, 0x80070057); // E_INVALIDARG
    } else {
        expect_equal(Vst3.kNoInterface, -1);
        expect_equal(Vst3.kNotImplemented, 3);
        expect_equal(Vst3.kInvalidArgument, 2);
    }
    expect_equal(Vst3.kResultOk, 0);
    expect_equal(Vst3.kResultFalse, 1);
} @test
