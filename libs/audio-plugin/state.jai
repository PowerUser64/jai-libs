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
// A `readonly` parameter isn't saved: the plugin writes it, and nothing needs it back.
//
// A plugin with a `save_state` procedure or EDITOR_LIMITS writes format 2, which goes on:
//
//     16+12n     4  u32 m, the number of extra bytes
//     20+12n     m  what its `save_state` wrote, which only its `load_state` reads
//     20+12n+m   8  with EDITOR_LIMITS: u32 width and height the host last gave the editor, logical pixels; 0 for the
//                   plugin's own size. A state without this field loads too, leaving the editor as it is.
//
// Values are saved by parameter id, in the order of the struct's fields, so a later version of a plugin can add,
// remove or reorder parameters and still load an older state: values with unknown ids are skipped, and parameters
// missing from the state keep their defaults, as do those it holds a NaN or an infinity for: one bad value doesn't cost
// the rest. A state from a newer state_version than the plugin's is refused.

STATE_MAGIC :: "JAPS";
STATE_FORMAT :: 1;
STATE_FORMAT_EXTRA :: 2;
STATE_HEADER_SIZE :: 16;
STATE_ENTRY_SIZE :: 12;

// A state being loaded, as the author's `migrate_state` sees it: what it held, and the values it will give.
Plugin_Saved_State :: struct {
    version: u32;           // the plugin's state_version when it was saved
    extra: [] u8;           // the bytes its `save_state` wrote, inside the state being loaded
    class: *Plugin_Class;
    entries: [] u8;         // the state's id and value pairs
    values: [] float64;     // what each parameter will be, by index: from the state, or its default
    has_editor_size: bool;  // the state holds the trailing size
    editor_width: int;
    editor_height: int;
}

// The value a state being loaded holds for the field `field`, even one this version no longer has, so long as its id
// was the default one, the hash of its name. With `id=`, use the overload taking the id.
saved_value :: (saved: *Plugin_Saved_State, field: string) -> value: float64, found: bool {
    value, found := saved_value(saved, param_id(field));
    return value, found;
}

saved_value :: (saved: *Plugin_Saved_State, id: u32) -> value: float64, found: bool {
    for 0..saved.entries.count / STATE_ENTRY_SIZE - 1 {
        at := it * STATE_ENTRY_SIZE;
        if get_u32(saved.entries, at) != id continue;
        bits := get_u64(saved.entries, at + 4);
        value := (cast(*float64) *bits).*;
        return value, is_finite_value(value);
    }
    return 0, false;
}

// Sets what parameter `field` will be once the state being loaded has loaded. It's clamped to the parameter's range
// after the hook. False if this version has no such field.
set_saved_value :: (saved: *Plugin_Saved_State, field: string, value: float64) -> found: bool {
    for saved.class.params if it.field == field {
        saved.values[it_index] = value;
        return true;
    }
    return false;
}

// Appends the state of `values`, one per parameter of `class`, to `out`, with `extra` if the class has `save_state`.
encode_state :: (class: *Plugin_Class, values: [] float64, out: *[..] u8, extra: [] u8 = .[], editor_width := 0, editor_height := 0) {
    assert(values.count == class.params.count);
    has_size := class.editor_min_width > 0;
    has_extra := class.save_extra != null || has_size;
    saved_count: u32;
    for class.params if !(it.flags & .READ_ONLY) saved_count += 1;
    for 0..3 array_add(out, STATE_MAGIC[it]);
    put_u32(out, ifx has_extra then cast(u32) STATE_FORMAT_EXTRA else STATE_FORMAT);
    put_u32(out, class.info.state_version);
    put_u32(out, saved_count);
    for class.params {
        if it.flags & .READ_ONLY continue;
        put_u32(out, it.id);
        put_u64(out, (cast(*u64) *values[it_index]).*);
    }
    if has_extra {
        put_u32(out, cast(u32) extra.count);
        array_add(out, ..extra);
    }
    if has_size {
        put_u32(out, cast(u32) editor_width);
        put_u32(out, cast(u32) editor_height);
    }
}

// Reads a state into `values`, one per parameter of `class`, which keep what they held for parameters the state
// doesn't name. The error is empty on success, else temporary text; on an error, `values` are unchanged. `saved`, if
// given, says what else the state held; its slices point into `bytes` and `values`.
decode_state :: (class: *Plugin_Class, bytes: [] u8, values: [] float64, saved: *Plugin_Saved_State = null) -> error: string {
    if bytes.count < STATE_HEADER_SIZE return tprint("the state is % bytes, too short for a header", bytes.count);
    for 0..3 if bytes[it] != STATE_MAGIC[it] return "the state isn't an audio-plugin state";
    format := get_u32(bytes, 4);
    if format != STATE_FORMAT && format != STATE_FORMAT_EXTRA return tprint("the state is format %, and this plugin reads formats % and %", format, STATE_FORMAT, STATE_FORMAT_EXTRA);
    version := get_u32(bytes, 8);
    if version > class.info.state_version return tprint("the state is from version % of %, newer than this one, %", version, class.info.name, class.info.state_version);
    count := cast(s64) get_u32(bytes, 12);
    entries_end := STATE_HEADER_SIZE + count * STATE_ENTRY_SIZE;
    extra: [] u8;
    has_size := false;
    if format == STATE_FORMAT_EXTRA {
        if bytes.count < entries_end + 4 return tprint("the state says it holds % values, but is % bytes", count, bytes.count);
        extra_count := cast(s64) get_u32(bytes, entries_end);
        whole := entries_end + 4 + extra_count;
        has_size = bytes.count == whole + 8;
        if bytes.count != whole && !has_size return tprint("the state says it holds % values and % extra bytes, but is % bytes", count, extra_count, bytes.count);
        extra = array_view(bytes, entries_end + 4, extra_count);
    } else if bytes.count != entries_end return tprint("the state says it holds % values, but is % bytes", count, bytes.count);
    for 0..count - 1 {
        at := STATE_HEADER_SIZE + it * STATE_ENTRY_SIZE;
        index := find_param(class.params, get_u32(bytes, at));
        if index < 0 continue;
        bits := get_u64(bytes, at + 4);
        value := (cast(*float64) *bits).*;
        if !is_finite_value(value) continue;    // that one keeps what it had; the rest of the session still loads
        values[index] = clamp_param(class.params[index], value);
    }
    if saved {
        saved.version = version;
        saved.extra = extra;
        saved.class = class;
        saved.entries = array_view(bytes, STATE_HEADER_SIZE, count * STATE_ENTRY_SIZE);
        saved.values = values;
        saved.has_editor_size = has_size;
        if has_size {
            saved.editor_width = get_u32(bytes, bytes.count - 8);
            saved.editor_height = get_u32(bytes, bytes.count - 4);
        }
    }
    return "";
}

#scope_file

is_finite_value :: (v: float64) -> bool #no_context { return v - v == 0; }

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
