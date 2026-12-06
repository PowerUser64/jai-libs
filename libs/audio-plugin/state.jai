// Saved state: a plugin's parameter values, as bytes a host keeps in its project and gives back later.
//
// Every number is little-endian:
//
//     offset  size  what
//     0       4     "JAPS", for Jai audio plugin state
//     4       4     u32 format: 1, the layout described here
//     8       4     u32 the plugin's Plugin_Info.state_version when saved
//     12      4     u32 n, the number of values
//     16      12n   n times: u32 parameter id, then its value as a float64
//
// Values are saved by parameter id, in the order of the struct's fields, so a later version of a plugin can add,
// remove or reorder parameters and still load an older state: values with unknown ids are skipped, and parameters
// missing from the state keep their defaults. A state from a newer state_version than the plugin's is refused.

STATE_MAGIC :: "JAPS";
STATE_FORMAT :: 1;
STATE_HEADER_SIZE :: 16;
STATE_ENTRY_SIZE :: 12;

// Appends the state of `values`, one per parameter of `class`, to `out`.
encode_state :: (class: *Plugin_Class, values: [] float64, out: *[..] u8) {
    assert(values.count == class.params.count);
    for 0..3 array_add(out, STATE_MAGIC[it]);
    put_u32(out, STATE_FORMAT);
    put_u32(out, class.info.state_version);
    put_u32(out, cast(u32) values.count);
    for class.params {
        put_u32(out, it.id);
        put_u64(out, (cast(*u64) *values[it_index]).*);
    }
}

// Reads a state into `values`, one per parameter of `class`, which keep what they held for parameters the state
// doesn't name. The error is empty on success, else temporary text; on an error, `values` are unchanged.
decode_state :: (class: *Plugin_Class, bytes: [] u8, values: [] float64) -> error: string {
    if bytes.count < STATE_HEADER_SIZE return tprint("the state is % bytes, too short for a header", bytes.count);
    for 0..3 if bytes[it] != STATE_MAGIC[it] return "the state isn't an audio-plugin state";
    format := get_u32(bytes, 4);
    if format != STATE_FORMAT return tprint("the state is format %, and this plugin reads format %", format, STATE_FORMAT);
    version := get_u32(bytes, 8);
    if version > class.info.state_version return tprint("the state is from version % of %, newer than this one, %", version, class.info.name, class.info.state_version);
    count := cast(s64) get_u32(bytes, 12);
    if bytes.count != STATE_HEADER_SIZE + count * STATE_ENTRY_SIZE return tprint("the state says it holds % values, but is % bytes", count, bytes.count);
    // Checked before anything changes, so a bad state leaves the values alone.
    for 0..count - 1 {
        bits := get_u64(bytes, STATE_HEADER_SIZE + it * STATE_ENTRY_SIZE + 4);
        value := (cast(*float64) *bits).*;
        if value != value return "the state holds a value that isn't a number";
    }
    for 0..count - 1 {
        at := STATE_HEADER_SIZE + it * STATE_ENTRY_SIZE;
        index := find_param(class.params, get_u32(bytes, at));
        if index < 0 continue;
        bits := get_u64(bytes, at + 4);
        values[index] = clamp_param(class.params[index], (cast(*float64) *bits).*);
    }
    return "";
}

#scope_file

put_u32 :: (out: *[..] u8, value: u32) {
    for 0..3 array_add(out, cast(u8) ((value >> (8 * it)) & 0xFF));
}

put_u64 :: (out: *[..] u8, value: u64) {
    for 0..7 array_add(out, cast(u8) ((value >> (8 * it)) & 0xFF));
}

get_u32 :: (bytes: [] u8, at: s64) -> u32 {
    value: u32;
    for 0..3 value |= (cast(u32) bytes[at + it]) << (8 * it);
    return value;
}

get_u64 :: (bytes: [] u8, at: s64) -> u64 {
    value: u64;
    for 0..7 value |= (cast(u64) bytes[at + it]) << (8 * it);
    return value;
}
