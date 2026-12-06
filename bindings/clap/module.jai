// CLAP, the CLever Audio Plugin API, version 1.2.11: the types and constants a plugin or a host needs, plus the few
// helpers the C headers define as macros or inline functions, and conversions between CLAP's C strings and Jai's.
//
// CLAP is an interface made of structs and function pointers, with no library behind it, so there is nothing to link.
// Most of it is the raw API, which you import under a name of your choice:
//
// ```jai
// C :: #import "clap/c";
// assert(C.CLAP_EXT_PARAMS == "clap.params");
// assert(size_of(C.clap_event_note) == 40);
// assert(clap_version_is_compatible(.{1, 2, 0}) && !clap_version_is_compatible(.{0, 9, 0}));
// ```
//
// In the raw API, names are CLAP's own (`clap_plugin`, `clap_event_note`, `CLAP_EXT_PARAMS`), so CLAP's documentation
// reads directly. Enums keep their C member names beside short ones: `C.CLAP_EVENT.NOTE_ON` is
// `C.CLAP_EVENT.CLAP_EVENT_NOTE_ON`. String ids are Jai string constants whose bytes end in a zero, so `.data` passes
// where CLAP wants a `const char *`. `clap_entry` isn't declared: a plugin defines it, as libs/audio-plugin does.
//
// Memory: nothing here allocates, except [clap_string_copy], which uses `context.allocator`.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// The CLAP version these headers are, as text. [clap_version_is_compatible] checks a version a host or plugin gives.
CLAP_VERSION_TEXT :: "1.2.11";

// A CLAP version: what `clap_version_t` holds.
Clap_Version :: struct {
    major, minor, revision: u32;
}

// Whether something built against CLAP `version` can work with these headers: any 1.x does, and 0.x, from before
// CLAP's first release, doesn't. The C header's inline `clap_version_is_compatible`.
clap_version_is_compatible :: (version: Clap_Version) -> bool #no_context {
    return version.major >= 1;
} @UseResult

// Whether `version` is older than `major.minor.revision`, as CLAP_VERSION_LT compares. Use it to decide whether a
// host or plugin knows something added in a later version.
clap_version_older_than :: (version: Clap_Version, major: u32, minor: u32, revision: u32) -> bool {
    if version.major != major return version.major < major;
    if version.minor != minor return version.minor < minor;
    return version.revision < revision;
} @UseResult

// The version of these headers, as the raw API's `clap_version_t` holds it.
clap_header_version :: () -> Clap_Version {
    return .{C.CLAP_VERSION_MAJOR, C.CLAP_VERSION_MINOR, C.CLAP_VERSION_REVISION};
} @UseResult

// A C string from CLAP as a Jai string, viewed in place, so it lasts as long as CLAP keeps the C string. Null gives "".
clap_string :: (text: *u8) -> string {
    if !text return "";
    return to_string(text);
} @UseResult

// Copies a C string from CLAP into `context.allocator`. Null gives "", which needs no freeing.
clap_string_copy :: (text: *u8) -> string {
    if !text return "";
    return copy_string(to_string(text));
}

// Whether the C string `id` from CLAP is `expected`, such as an extension id a host asks for against
// `C.CLAP_EXT_PARAMS`. Null is never equal.
clap_id_is :: (id: *u8, expected: string) -> bool #no_context {
    if !id return false;
    for 0..expected.count - 1 if id[it] != expected[it] || id[it] == 0 return false;
    return id[expected.count] == 0;
} @UseResult

// Writes `text` into one of CLAP's fixed-size char arrays, such as `clap_param_info.name`, always ending it with a
// zero. Text that doesn't fit is cut at the last whole UTF-8 character that does. Returns whether it all fit.
clap_write_string :: (buffer: [] u8, text: string) -> fitted: bool #no_context {
    if !buffer.count return text.count == 0;
    count := ifx text.count < buffer.count - 1 then text.count else buffer.count - 1;
    if count < text.count {
        // Don't cut a UTF-8 sequence in two: step back over continuation bytes.
        while count > 0 && (text[count] & 0xC0) == 0x80 count -= 1;
    }
    memcpy(buffer.data, text.data, count);
    buffer[count] = 0;
    return count == text.count;
}

// Advanced: helpers taking the raw API's types, for the draft embedded-hardware extension.

// The size of an embedded-hardware pixels event carrying `count` colours: CLAP_EMBEDDED_HARDWARE_PIXELS_SIZE.
clap_embedded_hardware_pixels_size :: (count: int) -> u32 {
    return cast(u32) (size_of(C.clap_embedded_hardware_event_pixels) + count * size_of(C.clap_color));
} @UseResult

// The colours that follow a pixels event in memory: clap_embedded_hardware_pixels_colors.
clap_embedded_hardware_pixels_colors :: (event: *C.clap_embedded_hardware_event_pixels) -> *C.clap_color {
    return cast(*C.clap_color) (event + 1);
} @UseResult
