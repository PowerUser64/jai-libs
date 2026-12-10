// The binding's layout and constants against a C compiler's reading of the same header. tests/abi/reference-*.txt
// are what tests/abi/abi_dump.c printed: reference-unix.txt from gcc on Linux x64 (and the same from clang, and from
// zig cc for Linux arm64), reference-windows.txt from a Windows build (since field sizes were added, from zig cc for
// x86_64-windows-gnu run under Wine). tools/check_abi.jai checks each against the platform's own C compiler in CI.
// Regenerate both halves with tools/make_abi_check.jai, then each reference with `jaic tools/check_abi.jai -interp --
// write` on Linux and on Windows.
#import "Basic";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "vst3";
#load "abi/dump.jai";

#if OS == .WINDOWS REFERENCE :: "reference-windows.txt";
else REFERENCE :: "reference-unix.txt";

layout_and_constants_match_c :: (t: *Test) {
    push_allocator(temp);
    reference, ok := read_entire_file(tprint("%abi/%", #filepath, REFERENCE));
    require(ok, tprint("can't read abi/%", REFERENCE));
    want := split(replace(reference, "\r\n", "\n"), "\n");
    got := split(abi_dump(), "\n");
    // A table this size is what the header has: 177 structs and their fields, 67 IDs, 600-odd strings, ...
    expect(want.count > 2000, tprint("the reference has only % lines", want.count));
    expect_equal(got.count, want.count);
    shown := 0;
    for i: 0..min(got.count, want.count) - 1 {
        if got[i] == want[i] continue;
        if shown < 20 log(t, "line %: binding has \"%\", C has \"%\"", i + 1, got[i], want[i]);
        shown += 1;
    }
    expect_equal(shown, 0, "lines differing from C");
} @test

// The table covers what tests could get wrong by construction: check a few rows against values known without it.
reference_holds_known_values :: (t: *Test) {
    push_allocator(temp);
    reference, ok := read_entire_file(tprint("%abi/%", #filepath, REFERENCE));
    require(ok);
    // IUnknown's ID is {00000000-0000-0000-C000-000000000046}: the same bytes in either order.
    expect(contains(reference, "\niid FUnknown_iid 0000000000000000c000000000000046\n"));
    #if OS == .WINDOWS {
        expect(contains(reference, "\nconst kNoInterface 02400080\n")); // E_NOINTERFACE, 0x80004002, little-endian
        expect(contains(reference, "\niid IPluginFactory_iid 1c814d7a11521f4aaed9d2ee0b43bf9f\n"));
    } else {
        expect(contains(reference, "\nconst kNoInterface ffffffff\n"));
        expect(contains(reference, "\niid IPluginFactory_iid 7a4d811c52114a1faed9d2ee0b43bf9f\n"));
    }
    expect(contains(reference, "\nstruct ProcessData size 80 align 8\n"));
    // Fields carry their size, and for numbers whether signed, unsigned or floating: the SDK declares numInputs an
    // int32 and a parameter's default value a double, after a uint32, three String128s of 256 bytes and an int32: at
    // 4 + 768 + 4 = 776. Steinberg's int8 is a plain char, whose signedness C leaves to the
    // platform (unsigned on Linux arm64), so its fields say only "char".
    expect(contains(reference, "\nfield ProcessData.numInputs 12 size 4 signed\n"));
    expect(contains(reference, "\nfield ProcessData.inputs 24 size 8\n"));
    expect(contains(reference, "\nfield ParameterInfo.defaultNormalizedValue 776 size 8 float\n"));
    expect(contains(reference, "\nfield LegacyMIDICCOutEvent.channel 1 size 1 char\n"));
    expect(contains(reference, "\ntypedef String128 size 256\n"));
} @test

every_vtable_has_matching_methods :: (t: *Test) {
    push_allocator(temp);
    mismatches := methods_mismatches();
    for mismatches log(t, "%", it);
    expect_equal(mismatches.count, 0);
} @test

platform_string_is_this_platforms :: (t: *Test) {
    #if OS == .WINDOWS want := "WIN";
    else #if OS == .MACOS want := "MAC";
    else want := "Linux";
    expect_equal(Vst3.kPlatformString, want);
} @test
