// Parameters: what `@Param` notes on an author's struct turn into, and reading, writing and printing their values.
//
// A note is `@Param` alone, or `@Param(` key=value pairs and words, separated by commas with no spaces `)`:
//
//     name=Output_Gain   what hosts show; an underscore is a space. Default: the field's name, capitalised
//     min=-60 max=24     the range; required for integers, 0 to 1 for floats if left out
//     unit=dB            shown after the value
//     digits=2           decimal places shown, for floats (default 2)
//     scale=log          how the host's and the knobs' travel maps onto the range (floats only; see [Param_Scale]):
//                        linear (the default), log (min must be above 0), exp, or skew with centre=
//     centre=1000        the value at half travel, for a skew curve (also center=; implies scale=skew)
//     id=7               a fixed id, kept in saved states and host automation (default: a hash of the field's name)
//     group=Filter       the section it's shown in: CLAP's module path and the generic editor's headings (an underscore is a space)
//     hidden             not shown to users
//     readonly           shown but not set by the host: a meter, which `process` writes. The editor, VST3's and LV2's
//                        hosts see what it wrote; it isn't automatable, and loading a state doesn't set it
//     bypass             the plugin's bypass switch (a bool)
//     no_automation      the host may not automate it, nor modulate it
//     no_modulation      the host may not modulate it: see modulation.jai. Floats can be, unless this is said
//     per_voice          the host may also modulate it for one note: see modulation.jai. For a plugin that takes notes
//
// A field's default value is its initializer. Floats (float32 or float64) are continuous; integers, bools and enums
// are stepped, and an enum's values are shown by name.
//
// A field that's a struct with @Param fields of its own, or a fixed array of one, takes `@Param_Group`, or
// `@Param_Group(name=Band)`, so each element is a group of parameters: an 8-band equalizer is `bands: [8] Band;
// @Param_Group(name=Band)`. In an array, the parameter `gain` of `bands[2]` has the group "Band 3", the name
// "Band 3 Gain", and the field name "bands_2_gain", which is what its id hashes and what `knob` takes.

// What a parameter's field holds.
Param_Kind :: enum u8 {
    FLOAT32;
    FLOAT64;
    INT;        // any signed or unsigned integer, 1 to 8 bytes
    BOOL;
    ENUM;       // stored like its integer type, shown by name
}

Param_Flags :: enum_flags u32 {
    AUTOMATABLE;
    STEPPED;
    HIDDEN;
    READ_ONLY;
    BYPASS;
    ENUM;
    MODULATABLE;    // a host may add an offset to it: see modulation.jai
    PER_VOICE;      // and a different one for each note
}

// One parameter, made at compile time from a `@Param` note. Adapters read these; authors rarely need to.
Param_Info :: struct {
    id: u32;
    name: string;
    field: string;          // the struct field's name
    unit: string;
    min: float64;
    max: float64;
    default_value: float64;
    flags: Param_Flags;
    kind: Param_Kind;
    digits: s32 = 2;
    offset: s64;            // of the field in the author's struct
    size: s32;              // of the field, for INT and ENUM
    signed: bool;           // for INT and ENUM
    enum_names: [] string;  // for ENUM, in order of value from `min`
    scale: Param_Scale;     // how a host's or knob's 0 to 1 maps onto min to max; see [param_from_normalized]
    centre: float64;        // for SKEW: the value at half travel, strictly between min and max
    group: string;          // the section it's shown in, or empty
}

// How normalized 0 to 1 (VST3's values, host automation lanes, generic editors, the GUI's knobs and
// sliders) maps onto a parameter's plain min to max. Saved states and CLAP keep plain values, so a scale changes
// nothing stored. Only continuous (float) parameters take one other than LINEAR.
Param_Scale :: enum u8 {
    LINEAR;     // value = min + n (max - min)
    LOG;        // value = min (max/min)^n: equal ratios for equal travel, so half way is sqrt(min max). min > 0
    SKEW;       // value = min + (max - min) n^k, k chosen so that half way is exactly `centre`
    EXP;        // n = (e^value - e^min) / (e^max - e^min): Faust's [scale:exp], finer near the top of the range
}

// The parameters of `T`, from its `@Param` notes. Runs at compile time; a bad note stops the build with a message
// naming the field. Ids are checked to be unique.
collect_params :: ($T: Type) -> [] Param_Info {
    result: [..] Param_Info;
    defaults: T;
    collect_from(*result, type_info(T), cast(*u8) *defaults, 0, "", "");
    return result;
}

// Adds the parameters of the struct `info` at `base` in the defaults to `result`: its @Param fields, and those of any
// @Param_Group ones. `prefix` goes before a field's name, and `group`, if not empty, is what they're shown under.
collect_from :: (result: *[..] Param_Info, info: *Type_Info_Struct, defaults: *u8, base: s64, prefix: string, group: string) {
    for member: info.members {
        if member.flags & .CONSTANT continue;
        note, group_note := "", "";
        for member.notes {
            if it == "Param" || begins_with(it, "Param(") note = it;
            if it == "Param_Group" || begins_with(it, "Param_Group(") group_note = it;
        }
        at := base + member.offset_in_bytes;
        if group_note {
            collect_group(result, member, group_note, defaults, at, prefix, group);
            continue;
        }
        if !note {
            // Notes inside a struct field that isn't marked would be left out without a word.
            assert(!holds_params(member.type), "audio-plugin: field % has @Param fields inside it, which aren't parameters without a note on it; write @Param_Group or @Param_Group(name=Something)", member.name);
            continue;
        }
        param := parse_param(member, note, defaults + at);
        param.offset = at;
        if prefix {
            default_id := fnv1a(member.name);
            param.field = tprint("%_%", prefix, member.name);
            if param.id == default_id param.id = fnv1a(param.field);
            if group param.name = tprint("% %", group, param.name);
        }
        if !param.group param.group = group;
        for result.* {
            assert(it.id != param.id, "audio-plugin: parameters % and % have the same id %; give one an id= in its @Param note", it.field, param.field, param.id);
        }
        array_add(result, param);
    }
}

// A @Param_Group field: one struct, or a fixed array of them.
collect_group :: (result: *[..] Param_Info, member: Type_Info_Struct_Member, note: string, defaults: *u8, at: s64, prefix: string, group: string) {
    name := title_case(member.name);
    if note.count > "Param_Group".count {
        assert(begins_with(note, "Param_Group(") && ends_with(note, ")"), "audio-plugin: % has a malformed note @%; write @Param_Group(name=Band) with no spaces", member.name, note);
        body := slice(note, 12, note.count - 13);
        assert(begins_with(body, "name="), "audio-plugin: % has @%; the only item @Param_Group takes is name=", member.name, note);
        name = replace(slice(body, 5, body.count - 5), "_", " ");
    }
    full :: (group: string, name: string) -> string { return ifx group then tprint("% %", group, name) else name; }
    here := ifx prefix then tprint("%_%", prefix, member.name) else member.name;
    t := member.type;
    if t.type == .STRUCT {
        collect_from(result, cast(*Type_Info_Struct) t, defaults, at, here, full(group, name));
        return;
    }
    if t.type == .ARRAY {
        a := cast(*Type_Info_Array) t;
        assert(a.array_type == .FIXED && a.element_type.type == .STRUCT, "audio-plugin: % has @Param_Group, which needs a struct or a fixed array of structs", member.name);
        for 0..a.array_count - 1 {
            collect_from(result, cast(*Type_Info_Struct) a.element_type, defaults, at + it * a.element_type.runtime_size, tprint("%_%", here, it), full(group, tprint("% %", name, it + 1)));
        }
        return;
    }
    assert(false, "audio-plugin: % has @Param_Group, which needs a struct or a fixed array of structs, and it's a %", member.name, t.type);
}


// Whether a value of this type has a @Param or @Param_Group inside it, through structs and fixed arrays.
holds_params :: (t: *Type_Info) -> bool {
    if t.type == .ARRAY {
        a := cast(*Type_Info_Array) t;
        return a.array_type == .FIXED && holds_params(a.element_type);
    }
    if t.type != .STRUCT return false;
    for member: (cast(*Type_Info_Struct) t).members {
        if member.flags & .CONSTANT continue;
        for member.notes if it == "Param" || begins_with(it, "Param(") || it == "Param_Group" || begins_with(it, "Param_Group(") return true;
        if holds_params(member.type) return true;
    }
    return false;
}

// Reads parameter `param` of the struct at `user`, as CLAP's double.
read_param :: (user: *void, param: Param_Info) -> float64 {
    p := (cast(*u8) user) + param.offset;
    if param.kind == {
        case .FLOAT32; return (cast(*float32) p).*;
        case .FLOAT64; return (cast(*float64) p).*;
        case .BOOL;    return ifx (cast(*bool) p).* then 1.0 else 0.0;
    }
    return cast(float64) read_integer(p, param.size, param.signed);
}

// Writes `value` into parameter `param` of the struct at `user`, clamped to its range and rounded if stepped.
write_param :: (user: *void, param: Param_Info, value: float64) {
    v := clamp_param(param, value);
    p := (cast(*u8) user) + param.offset;
    if param.kind == {
        case .FLOAT32; (cast(*float32) p).* = cast(float32) v;
        case .FLOAT64; (cast(*float64) p).* = v;
        case .BOOL;    (cast(*bool) p).* = v >= 0.5;
        case;          write_integer(p, param.size, cast(s64) v);
    }
}

// Whether `x` is a number: neither a NaN nor infinite. What a host sends goes through this, or through [clamp_param], before it's
// used. Written without `<` on purpose: on the official compiler an ordered comparison with a NaN is true beside && and || and after
// !, and only `x == x` is right everywhere. No context: safe on the audio thread.
is_number :: inline (x: float64) -> bool #no_context {
    d := x - x;             // 0, or a NaN for both
    return d == d;
}

// Whether a plugin can run at this sample rate: 1 Hz to 10 MHz, far beyond what any host uses. A rate near 0, though a number, gives
// infinite times.
is_sample_rate :: inline (rate: float64) -> bool #no_context {
    return is_number(rate) && rate >= 1 && rate <= 1.0e7;
}

// Whether a host's tempo is one to pass on, in beats per minute: 0 to 100,000. Hosts stop near 1000.
is_tempo :: inline (tempo: float64) -> bool #no_context {
    return is_number(tempo) && tempo >= 0 && tempo <= 1.0e5;
}

// `value` within the parameter's range, and rounded to a whole number if it's stepped. NaN gives the default.
clamp_param :: (param: Param_Info, value: float64) -> float64 {
    v := value;
    if !(v == v) return param.default_value;
    if v < param.min v = param.min;
    if v > param.max v = param.max;
    if param.flags & .STEPPED v = floor(v + 0.5);
    return v;
} @UseResult

// A host's ramp for the parameter, from `start` to `end`, at `fraction` of its way. At 0 and 1 it's exactly what the host gave. Between
// them an infinity counts as the range's end, since a way from or to infinity has no points. With a NaN for an end they're NaNs, so no change.
// An Audio Unit's ends are float32. They're subtracted as float64 here: in float32 the difference is rounded, which moves some points by a
// few millionths and makes some ramps miss their end.
ramp_value :: (param: Param_Info, start: float64, end: float64, fraction: float64) -> float64 #no_context {
    if fraction <= 0 return start;
    if fraction >= 1 return end;
    if !(start == start) return start;
    if !(end == end) return end;
    a, b := start, end;
    if !is_number(a) a = ifx a > 0 then param.max else param.min;
    if !is_number(b) b = ifx b > 0 then param.max else param.min;
    return a + (b - a) * fraction;
} @UseResult

// The value as hosts show it, in temporary storage: "-6.02 dB", "On", an enum's name.
param_to_text :: (param: Param_Info, value: float64) -> string {
    v := clamp_param(param, value);
    if param.kind == {
        case .BOOL; return ifx v >= 0.5 then "On" else "Off";
        case .ENUM;
            index := cast(int) (v - param.min);
            if index >= 0 && index < param.enum_names.count return param.enum_names[index];
    }
    number: string;
    if param.flags & .STEPPED number = tprint("%", cast(s64) v);
    else {
        // Negative zero would print as "-0.00", which reads back as a different value's text.
        if v == 0 v = 0;
        number = tprint("%", formatFloat(v, trailing_width = param.digits, zero_removal = .NO));
        // Nor a small negative value that rounds to zero: "-0.00" reads back as a different value's text.
        if number[0] == #char "-" {
            nonzero := false;
            for 1..number.count - 1 if number[it] != #char "0" && number[it] != #char "." nonzero = true;
            if !nonzero number = slice(number, 1, number.count - 1);
        }
    }
    if param.unit return tprint("% %", number, param.unit);
    return number;
}

// Reads what [param_to_text] writes, or a plain number, with or without the unit. "inf" and "-inf" are the range's
// ends. Returns false for text it can't read, and for a NaN.
text_to_param :: (param: Param_Info, text: string) -> float64, ok: bool {
    t := trim(text);
    if param.unit && ends_with(t, param.unit) t = trim(slice(t, 0, t.count - param.unit.count));
    if param.kind == .BOOL {
        if t == "On" || t == "on" || t == "true" return 1, true;
        if t == "Off" || t == "off" || t == "false" return 0, true;
    }
    if param.kind == .ENUM {
        for param.enum_names if it == t return param.min + it_index, true;
    }
    // Words are read here, and only what starts as a number is left to string_to_float64: Jacket's also reads "inf" and "nan", and the
    // official compiler's doesn't (round 14).
    word := t;
    end := param.max;
    if t && (t[0] == #char "-" || t[0] == #char "+") {
        if t[0] == #char "-" end = param.min;
        word = slice(t, 1, t.count - 1);
    }
    if is_word(word, "inf") || is_word(word, "infinity") return end, true;
    if !word || !((word[0] >= #char "0" && word[0] <= #char "9") || word[0] == #char ".") return 0, false;
    value, ok, rest := string_to_float64(t);
    if !ok || trim(rest) != "" return 0, false;
    if !(value == value) return 0, false;       // a NaN is no change, and no text for a value
    return clamp_param(param, value), true;
}

// The index of the parameter with CLAP-style `id` in `params`, or -1.
find_param :: (params: [] Param_Info, id: u32) -> int #no_context {
    for params if it.id == id return it_index;
    return -1;
} @UseResult

// The id a parameter gets from `key` when it has no id= of its own: FNV-1a (32 bits), as for a field's name. For
// parameters made at run time (see [join_runtime_params]), from something stable such as a control's path.
param_id :: (key: string) -> u32 {
    return fnv1a(key);
} @UseResult

// Parameters known only at run time: a plugin may have `runtime_params :: () -> [] Param_Info` inside its struct,
// which [make_plugin_class] calls once per loaded library, on the thread of the host's first call into it (CLAP's
// init, VST3's GetPluginFactory, the AU factory: all the main thread), before any instance
// exists. Each one it returns is described as a @Param note would be, and still names a place in the struct by
// `offset` (and `size`, `signed` for INT and ENUM), such as an element of an array field, which the core reads and
// writes as it does a field: the same atomics, sample-accurate events and state. `field` may be empty.
//
// This joins them after the @Param ones, into heap memory that lasts as long as the library. One that's wrong (no
// name, a range that's empty or doesn't hold its default, a place outside the struct, an id already taken) is left out,
// with the reason on standard error, so a bad run-time list can't stop the host. STEPPED is set for integers, bools and
// enums, and ENUM for enums, as for fields; AUTOMATABLE and MODULATABLE aren't, so say them if you want them.
join_runtime_params :: (fixed: [] Param_Info, extra: [] Param_Info, struct_size: s64, plugin: string) -> [] Param_Info {
    push_allocator(heap());
    result := NewArray(fixed.count + extra.count, Param_Info);
    for fixed result[it_index] = it;
    count := fixed.count;
    for extra {
        p := it;
        if p.kind == .INT || p.kind == .BOOL || p.kind == .ENUM p.flags |= .STEPPED;
        if p.kind == .ENUM p.flags |= .ENUM;
        if p.flags & .READ_ONLY p.flags &= ~.AUTOMATABLE;
        if p.flags & (.STEPPED | .READ_ONLY) p.flags &= ~(.MODULATABLE | .PER_VOICE);
        if !(p.flags & .MODULATABLE) p.flags &= ~.PER_VOICE;
        if p.kind == .FLOAT32 p.size = 4;
        if p.kind == .FLOAT64 p.size = 8;
        if p.kind == .BOOL p.size = 1;
        round_to_the_field(*p);
        error := check_runtime_param(p, struct_size);
        if !error for 0..count - 1 if result[it].id == p.id error = tprint("its id % is taken by \"%\"", p.id, result[it].name);
        if error {
            print("audio-plugin: % leaves out run-time parameter % \"%\": %\n", plugin, it_index, p.name, error, to_standard_error = true);
            continue;
        }
        result[count] = p;
        count += 1;
    }
    result.count = count;
    return result;
}

// A parameter's plain value as 0 to 1, through its scale: what VST3 hosts see, and where a knob points.
// Outside the range clamps; NaN gives 0. min gives exactly 0 and max exactly 1. A stepped parameter's value k steps
// up gives k / steps. Exact inverse of [param_from_normalized], to rounding. No context: safe on the audio thread.
param_to_normalized :: (p: Param_Info, plain: float64) -> float64 #no_context {
    if !(p.min == p.min && p.max == p.max && p.min < p.max) return 0;
    v := plain;
    if !(v == v) || v <= p.min return 0;
    if v >= p.max return 1;
    n: float64;
    if p.flags & .STEPPED n = (v - p.min) / (p.max - p.min);
    else if p.scale == {
        case .LOG;  n = nc_log(v / p.min) / nc_log(p.max / p.min);
        case .SKEW; n = nc_pow((v - p.min) / (p.max - p.min), 1 / skew_exponent(p));
        case .EXP;  d := nc_exp(p.min - p.max); n = (nc_exp(v - p.max) - d) / (1 - d);
        case;       n = (v - p.min) / (p.max - p.min);
    }
    return ifx n < 0 then 0.0 else ifx n > 1 then 1.0 else n;
}

// The plain value at normalized `n` (clamped to 0 to 1; NaN gives min), through the parameter's scale. A stepped
// parameter takes equal shares of 0 to 1, one per value, as the VST3 SDK's RangeParameter::toPlain does: with s
// steps, value min + k for n in [k / (s+1), (k+1) / (s+1)). No context: safe on the audio thread.
param_from_normalized :: (p: Param_Info, normalized: float64) -> float64 #no_context {
    n := normalized;
    if !(n == n) || n <= 0 return p.min;
    if n >= 1 return p.max;
    if p.flags & .STEPPED {
        steps := p.max - p.min;
        k := cast(float64) cast(s64) (n * (steps + 1));     // n > 0, so truncation is floor
        if k > steps k = steps;
        return p.min + k;
    }
    if p.scale == {
        case .LOG;  return p.min * nc_exp(n * nc_log(p.max / p.min));
        case .SKEW; return p.min + (p.max - p.min) * nc_pow(n, skew_exponent(p));
        case .EXP;  d := nc_exp(p.min - p.max); return p.max + nc_log(d + n * (1 - d));
    }
    return p.min + n * (p.max - p.min);
}

// Why `p`'s scale can't be used, or "" if it can: LOG needs min above 0, SKEW a centre strictly inside the range,
// and only continuous parameters take a scale other than LINEAR.
param_scale_error :: (p: Param_Info) -> string {
    if p.scale == .LINEAR return "";
    if p.flags & .STEPPED || p.kind == .INT || p.kind == .BOOL || p.kind == .ENUM
        return tprint("scale=% is for continuous (float) parameters; a stepped one is always linear", to_lower_copy(tprint("%", p.scale)));
    if p.scale == .LOG && !(p.min == p.min && p.min > 0) return tprint("scale=log needs min above 0, and min is %", preset_number(p.min));
    if p.scale == .SKEW && (!(p.centre == p.centre) || p.centre <= p.min || p.centre >= p.max) return tprint("scale=skew needs centre= strictly between min % and max %, and centre is %", preset_number(p.min), preset_number(p.max), preset_number(p.centre));
    return "";
}

#scope_file

skew_exponent :: (p: Param_Info) -> float64 #no_context {
    return nc_log((p.centre - p.min) / (p.max - p.min)) / nc_log(0.5);
}

nc_pow :: (x: float64, y: float64) -> float64 #no_context { if x <= 0 return 0; return nc_exp(y * nc_log(x)); }

// Natural log and e^x without a context, for the audio thread: x = m 2^e, atanh series on m.
nc_log :: (x: float64) -> float64 #no_context {
    if !(x == x && x > 0) return -1.0e308;
    bits := (cast(*u64) *x).*;
    e := cast(s64) ((bits >> 52) & 0x7FF) - 1023;
    mb := (bits & 0x000F_FFFF_FFFF_FFFF) | 0x3FF0_0000_0000_0000;
    m := (cast(*float64) *mb).*;
    if m > 1.4142135623730951 { m *= 0.5; e += 1; }
    z := (m - 1) / (m + 1);
    z2 := z * z;
    term := z;
    total := z;
    for k: 1..24 { term *= z2; total += term / cast(float64) (2 * k + 1); }
    return 2 * total + cast(float64) e * 0.693147180559945309417;
}

nc_exp :: (x: float64) -> float64 #no_context {
    if x > 709 return 1.0e308;
    if x < -708 return 0;
    k := cast(s64) (x * 1.4426950408889634 + ifx x >= 0 then 0.5 else -0.5);
    r := (x - cast(float64) k * 0.6931471803691238) - cast(float64) k * 1.9082149292705877e-10;
    term: float64 = 1;
    total: float64 = 1;
    for i: 1..20 { term *= r / cast(float64) i; total += term; }
    bits := cast(u64) (k + 1023) << 52;
    return total * (cast(*float64) *bits).*;
}

parse_param :: (member: Type_Info_Struct_Member, note: string, default_pointer: *u8) -> Param_Info {
    param: Param_Info;
    param.field = member.name;
    param.offset = member.offset_in_bytes;
    param.flags = .AUTOMATABLE;
    param.name = title_case(member.name);
    param.id = fnv1a(member.name);

    t := member.type;
    has_min, has_max := false;
    has_scale, has_centre := false;
    no_modulation := false;
    if t.type == {
        case .FLOAT;
            param.kind = ifx t.runtime_size == 4 then .FLOAT32 else .FLOAT64;
            param.min, param.max = 0, 1;
        case .INTEGER;
            param.kind = .INT;
            param.flags |= .STEPPED;
            param.size = cast(s32) t.runtime_size;
            param.signed = (cast(*Type_Info_Integer) t).signed;
        case .BOOL;
            param.kind = .BOOL;
            param.flags |= .STEPPED;
            param.min, param.max = 0, 1;
            has_min, has_max = true;
        case .ENUM;
            e := cast(*Type_Info_Enum) t;
            assert(!(e.enum_type_flags & .FLAGS), "audio-plugin: % is an enum_flags; a parameter needs a plain enum", member.name);
            param.kind = .ENUM;
            param.flags |= .STEPPED | .ENUM;
            param.size = cast(s32) t.runtime_size;
            param.signed = e.internal_type.signed;
            assert(e.values.count > 0, "audio-plugin: % is an enum with no values", member.name);
            // Values must run without gaps, so the host's steps match them one for one.
            for e.values {
                assert(it == e.values[0] + it_index, "audio-plugin: the values of enum parameter % must count up by one from the first", member.name);
            }
            param.min = cast(float64) e.values[0];
            param.max = cast(float64) e.values[e.values.count - 1];
            names: [..] string;
            for e.names array_add(*names, title_case(it));
            param.enum_names = names;
            has_min, has_max = true;
        case;
            assert(false, "audio-plugin: % is a %, which can't be a parameter; use a float, an integer, a bool or an enum, or @Param_Group for a struct or an array of them", member.name, t.type);
    }

    if note.count > "Param".count {
        assert(begins_with(note, "Param(") && ends_with(note, ")"), "audio-plugin: % has a malformed note @%; write @Param(min=0,max=1) with no spaces", member.name, note);
        body := slice(note, 6, note.count - 7);
        for item: split(body, ",") {
            if !item continue;
            key, value := item, "";
            equals := find_index_from_left(item, "=");
            if equals >= 0 { key = slice(item, 0, equals); value = slice(item, equals + 1, item.count - equals - 1); }
            if key == {
                case "name";  param.name = replace(value, "_", " ");
                case "unit";  param.unit = replace(value, "_", " ");
                case "group"; param.group = replace(value, "_", " ");
                case "min";   param.min = number(member.name, key, value); has_min = true;
                case "max";   param.max = number(member.name, key, value); has_max = true;
                case "digits"; param.digits = cast(s32) number(member.name, key, value);
                case "id";    param.id = cast(u32) number(member.name, key, value);
                case "hidden";   param.flags |= .HIDDEN;
                case "readonly"; param.flags |= .READ_ONLY;
                case "bypass";   param.flags |= .BYPASS;
                case "no_automation"; param.flags &= ~.AUTOMATABLE;
                case "no_modulation"; no_modulation = true;
                case "per_voice";     param.flags |= .PER_VOICE;
                case "scale";
                    if value == {
                        case "linear"; param.scale = .LINEAR;
                        case "log";    param.scale = .LOG;
                        case "exp";    param.scale = .EXP;
                        case "skew";   param.scale = .SKEW;
                        case; assert(false, "audio-plugin: % has @Param scale=%; known scales are linear, log, exp and skew (with centre=)", member.name, value);
                    }
                    has_scale = true;
                case "centre"; #through;
                case "center"; param.centre = number(member.name, key, value); has_centre = true;
                case; assert(false, "audio-plugin: % has an unknown @Param item \"%\"; known are name, min, max, unit, digits, id, group, scale, centre, hidden, readonly, bypass, no_automation, no_modulation and per_voice", member.name, item);
            }
        }
    }
    if param.flags & .READ_ONLY param.flags &= ~.AUTOMATABLE;   // the plugin writes it: there's nothing for a host to automate, and CLAP hosts and clap-validator refuse both flags
    if param.flags & .AUTOMATABLE && !(param.flags & .STEPPED) && !no_modulation param.flags |= .MODULATABLE;
    if param.flags & .PER_VOICE assert((param.flags & .MODULATABLE) != 0, "audio-plugin: % is marked per_voice, so a host must be able to modulate it: it has to be a float, and neither readonly, no_automation nor no_modulation", member.name);
    if param.kind == .INT assert(has_min && has_max, "audio-plugin: integer parameter % needs min= and max= in its @Param note", member.name);
    if param.flags & .BYPASS assert(param.kind == .BOOL, "audio-plugin: % is marked bypass, so it must be a bool", member.name);
    noted_min, noted_max := param.min, param.max;
    round_to_the_field(*param);
    holder := ifx param.kind == .FLOAT32 then "a float" else "a parameter";
    assert(is_number(param.min), "audio-plugin: % has min %, which % can't hold", member.name, preset_number(noted_min), holder);
    assert(is_number(param.max), "audio-plugin: % has max %, which % can't hold", member.name, preset_number(noted_max), holder);
    assert(param.min < param.max, "audio-plugin: % has min % and max %; min must be smaller", member.name, preset_number(param.min), preset_number(param.max));
    assert(param.id != 0xFFFF_FFFF, "audio-plugin: % has id 0xFFFFFFFF, which formats reserve to mean none", member.name);
    if has_centre && !has_scale param.scale = .SKEW;
    assert(!has_centre || param.scale == .SKEW, "audio-plugin: % has centre=, which only scale=skew uses", member.name);
    assert(param.scale != .SKEW || has_centre, "audio-plugin: % has scale=skew, which needs centre=, the value at half travel", member.name);
    scale_error := param_scale_error(param);
    assert(!scale_error, "audio-plugin: %: %", member.name, scale_error);

    if param.kind == {
        case .FLOAT32; param.default_value = (cast(*float32) default_pointer).*;
        case .FLOAT64; param.default_value = (cast(*float64) default_pointer).*;
        case .BOOL;    param.default_value = ifx (cast(*bool) default_pointer).* then 1.0 else 0.0;
        case;          param.default_value = cast(float64) read_integer(default_pointer, param.size, param.signed);
    }
    assert(is_number(param.default_value), "audio-plugin: % starts at %, which isn't a number a parameter can hold", member.name, preset_number(param.default_value));
    assert(param.default_value >= param.min && param.default_value <= param.max, "audio-plugin: % starts at %, outside its range % to %", member.name, preset_number(param.default_value), preset_number(param.min), preset_number(param.max));
    return param;
}

// A float parameter's range, as the floats its field can hold: min=0.7 is 0.6999999881. The range every format
// advertises, the checks of a default or a preset, and normalizing all use these, so a field at either end is in the
// range, and normalizes to exactly 0 or 1. Its default is the field's own, a float already, except at run time.
round_to_the_field :: (p: *Param_Info) {
    if p.kind != .FLOAT32 return;
    p.min = cast(float32) p.min;
    p.max = cast(float32) p.max;
    p.default_value = cast(float32) p.default_value;
}

check_runtime_param :: (p: Param_Info, struct_size: s64) -> error: string {
    if !p.name return "it has no name";
    if p.id == 0xFFFF_FFFF return "its id is 0xFFFFFFFF, which formats reserve to mean none";
    if p.kind == .INT || p.kind == .ENUM {
        if p.size != 1 && p.size != 2 && p.size != 4 && p.size != 8 return tprint("its size is %; integers are 1, 2, 4 or 8 bytes", p.size);
    }
    if p.offset < 0 || p.offset + p.size > struct_size return tprint("bytes % to % are outside the struct, which is % bytes", p.offset, p.offset + p.size, struct_size);
    if !is_number(p.min) || !is_number(p.max) || !is_number(p.default_value) {
        return tprint("its min %, max % or default % isn't a number % can hold", preset_number(p.min), preset_number(p.max), preset_number(p.default_value), ifx p.kind == .FLOAT32 then "a float" else "a parameter");
    }
    if p.min >= p.max return tprint("its range % to % is empty", preset_number(p.min), preset_number(p.max));
    if p.default_value < p.min || p.default_value > p.max return tprint("its default % is outside % to %", preset_number(p.default_value), preset_number(p.min), preset_number(p.max));
    if p.kind == .BOOL && (p.min != 0 || p.max != 1) return "a bool's range is 0 to 1";
    if p.kind == .ENUM && p.enum_names.count != cast(int) (p.max - p.min) + 1 return tprint("it has % names for % values", p.enum_names.count, cast(int) (p.max - p.min) + 1);
    if p.flags & .BYPASS && p.kind != .BOOL return "only a bool can be the bypass";
    return param_scale_error(p);
}

number :: (field: string, key: string, text: string) -> float64 {
    value, ok, rest := string_to_float64(text);
    assert(ok && rest == "", "audio-plugin: % has @Param %=%, which isn't a number", field, key, text);
    return value;
}

// Whether `text` is `word`, which is in small letters, in any case.
is_word :: (text: string, word: string) -> bool {
    if text.count != word.count return false;
    for 0..text.count - 1 {
        c := text[it];
        if c >= #char "A" && c <= #char "Z" c += #char "a" - #char "A";
        if c != word[it] return false;
    }
    return true;
}

// "gain_db" -> "Gain Db", "HARD_CLIP" -> "Hard Clip"
title_case :: (name: string) -> string {
    result := copy_string(name);
    start := true;
    for 0..result.count - 1 {
        c := result[it];
        if c == #char "_" { result[it] = #char " "; start = true; continue; }
        if start && c >= #char "a" && c <= #char "z" result[it] = c - (#char "a" - #char "A");
        if !start && c >= #char "A" && c <= #char "Z" result[it] = c + (#char "a" - #char "A");
        start = false;
    }
    return result;
}

// FNV-1a, 32 bits: a parameter's default id, stable while its field keeps its name.
fnv1a :: (text: string) -> u32 {
    hash: u32 = 2166136261;
    for 0..text.count - 1 {
        hash ^= text[it];
        hash *= 16777619;
    }
    if hash == 0xFFFF_FFFF hash = 0;
    return hash;
}

#scope_module

read_integer :: (p: *u8, size: s32, signed: bool) -> s64 {
    if size == {
        case 1; return ifx signed then cast(s64) (cast(*s8) p).*  else cast(s64) p.*;
        case 2; return ifx signed then cast(s64) (cast(*s16) p).* else cast(s64) (cast(*u16) p).*;
        case 4; return ifx signed then cast(s64) (cast(*s32) p).* else cast(s64) (cast(*u32) p).*;
    }
    return (cast(*s64) p).*;
}

write_integer :: (p: *u8, size: s32, value: s64) {
    if size == {
        case 1; (cast(*u8) p).* = cast,no_check(u8) value;
        case 2; (cast(*u16) p).* = cast,no_check(u16) value;
        case 4; (cast(*u32) p).* = cast,no_check(u32) value;
        case;   (cast(*s64) p).* = value;
    }
}
