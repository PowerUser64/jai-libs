// Audio Units (version 2): the types and constants of Apple's AudioUnit and AudioToolbox C APIs that a plugin or a
// host needs, with helpers for four-character codes and CoreFoundation strings. The procedures exist only on macOS,
// where they come from the system's AudioToolbox and CoreFoundation frameworks; types and constants compile anywhere.
//
// ```jai
// assert(four_char_code("aufx") == 0x61756678);
// assert(four_char_text(0x6C70636D) == "lpcm");
// ```
//
// The raw API is `C :: #import "audio-unit/c";`, under Apple's names. It's written by hand rather than generated,
// since Apple's headers can't be redistributed; tools/layout.jai checks it against them.
//
// Memory: CoreFoundation objects follow Apple's rules (release what you create); [cf_string] makes one you release
// with `C.CFRelease`. Text returned here is temporary.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// A four-character code as Apple stores it: "aufx" is 0x61756678, first character in the high byte. `text` must be
// exactly four ASCII characters.
four_char_code :: (text: string) -> u32 {
    assert(text.count == 4, "audio-unit.four_char_code: \"%\" isn't four characters", text);
    return ((cast(u32) text[0]) << 24) | ((cast(u32) text[1]) << 16) | ((cast(u32) text[2]) << 8) | cast(u32) text[3];
} @UseResult

// A four-character code as text, in temporary storage: 0x61756678 is "aufx".
four_char_text :: (code: u32) -> string {
    s := talloc_string(4);
    for 0..3 s[it] = cast(u8) ((code >> (8 * (3 - it))) & 0xFF);
    return s;
} @UseResult

#if OS == .MACOS {
    // A new CFString holding `text`. Release it with `C.CFRelease`.
    cf_string :: (text: string) -> C.CFStringRef {
        return C.CFStringCreateWithCString(null, temp_c_string(text), C.kCFStringEncodingUTF8);
    }

    // A CFString's text, in temporary storage. Null gives "".
    from_cf_string :: (s: C.CFStringRef) -> string {
        if !s return "";
        buffer := cast(*u8) talloc(1024);
        if !C.CFStringGetCString(s, buffer, 1024, C.kCFStringEncodingUTF8) return "";
        return to_string(buffer);
    }
}
