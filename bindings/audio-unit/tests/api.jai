// The helpers, against codes from Apple's documentation, and on macOS a round trip through the real CoreFoundation.
#import "Basic";
#import "Extensions/Testing";
#import "audio-unit";
C :: #import "audio-unit/c";

four_char_codes :: (t: *Test) {
    expect_equal(four_char_code("aufx"), cast(u32) C.kAudioUnitType_Effect);
    expect_equal(four_char_code("aumu"), cast(u32) C.kAudioUnitType_MusicDevice);
    expect_equal(four_char_code("lpcm"), cast(u32) 0x6C70636D);
    expect_equal(four_char_text(0x61756678), "aufx");
    expect_equal(four_char_text(four_char_code("Jail")), "Jail");
} @test

#if OS == .MACOS {
    cf_strings_round_trip :: (t: *Test) {
        s := cf_string("Gain é");
        defer C.CFRelease(s);
        expect(s != null);
        expect_equal(C.CFGetTypeID(s), C.CFStringGetTypeID());
        expect_equal(from_cf_string(s), "Gain é");
        expect_equal(from_cf_string(null), "");
    } @test

    cf_dictionaries_use_the_type_callbacks :: (t: *Test) {
        // With kCFType callbacks, a key made separately finds the value: they compare by content.
        d := C.CFDictionaryCreateMutable(null, 0, *C.kCFTypeDictionaryKeyCallBacks, *C.kCFTypeDictionaryValueCallBacks);
        defer C.CFRelease(d);
        key := cf_string("data");
        bytes := u8.[1, 2, 3];
        data := C.CFDataCreate(null, bytes.data, 3);
        C.CFDictionarySetValue(d, key, data);
        C.CFRelease(key);
        C.CFRelease(data);
        other := cf_string("data");
        defer C.CFRelease(other);
        found := C.CFDictionaryGetValue(d, other);
        expect(found != null);
        if found {
            expect_equal(C.CFDataGetLength(found), 3);
            expect_equal(C.CFDataGetBytePtr(found)[2], 3);
        }
    } @test
}
