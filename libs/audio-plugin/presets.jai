// Factory presets: named sets of parameter values that a plugin lists for its host and its editor. A plugin writes
// them inside its struct, as values of the struct itself, so the compiler checks each field's name and type, and a
// parameter a preset leaves out has its default:
//
// ```jai,ignore
// Filter :: struct {
//     cutoff: float = 1000; @Param(min=20,max=20000,unit=Hz,scale=log)
//     mode: Mode;           @Param
//     PRESETS :: Plugin_Preset(Filter).[
//         .{"Init", .{}},
//         .{"Warm", .{cutoff = 800, mode = .LOW}},
//     ];
// }
// ```
//
// See the README's Presets section for what each format does with them.

// One preset of a plugin `T`: its name and `T`'s fields as this preset has them.
Plugin_Preset :: struct (T: Type) {
    name: string;
    values: T;
}

// A preset as adapters and editors see it, made at compile time by [collect_presets].
Preset_Info :: struct {
    name: string;
    values: [] float64;     // plain values, by the index of each `@Param` parameter
}

// The presets in `T.PRESETS`, checked. Runs at compile time: a build stops, naming the preset and the field, for an empty
// or repeated name, a value outside its parameter's range, or a preset that sets anything a preset can't: a `readonly`
// parameter, the `bypass` parameter, or a field that isn't a parameter (a preset is parameters only; see the README).
collect_presets :: ($T: Type) -> [] Preset_Info {
    first: type_of(T.PRESETS[0]);
    #assert(type_of(first.values) == T, "audio-plugin: PRESETS must be a list of Plugin_Preset(T), with T the plugin's own struct");
    params := collect_params(T);
    defaults: T;
    result: [..] Preset_Info;
    for preset: T.PRESETS {
        assert(preset.name.count > 0, "audio-plugin: preset % of % has no name", it_index, T);
        for result assert(it.name != preset.name, "audio-plugin: % has two presets named \"%\"", T, preset.name);
        for result assert(preset_uri_name(it.name) != preset_uri_name(preset.name), "audio-plugin: presets \"%\" and \"%\" of % would have the same LV2 URI", it.name, preset.name, T);
        values := preset.values;
        check_preset_fields(preset.name, type_info(T), cast(*u8) *values, cast(*u8) *defaults, "");
        info := Preset_Info.{name = preset.name, values = NewArray(params.count, float64)};
        for p, i: params {
            v := read_param(*values, p);
            info.values[i] = v;
            base := read_param(*defaults, p);
            if p.flags & .READ_ONLY {
                assert(v == base, "audio-plugin: preset \"%\" sets %, which is readonly: the plugin writes it, so a preset can't", preset.name, p.field);
            } else if p.flags & .BYPASS {
                assert(v == base, "audio-plugin: preset \"%\" sets %, the bypass switch, which stays as the user left it", preset.name, p.field);
            } else {
                // A float field holds its range's ends rounded to a float, as it does the value: 0.33333334 is
                // 0.3333333433 in a float, above 0.33333334, and a preset at the end of its range is still in it.
                low, high := p.min, p.max;
                if p.kind == .FLOAT32 { low = cast(float32) low; high = cast(float32) high; }
                assert(v >= low && v <= high, "audio-plugin: preset \"%\" sets % to %, outside its range % to %", preset.name, p.field, preset_number(v), preset_number(p.min), preset_number(p.max));
            }
        }
        array_add(*result, info);
    }
    return result;
}

// A number for a message, to 9 significant digits, enough to tell two floats apart, with no zeros at the end: 24,
// -6.0206, 0.333333343, 1.2345678e-07. Temporary text.
preset_number :: (v: float64) -> string {
    a := ifx v < 0 then -v else v;
    if a != 0 && (a < 1.0e-4 || a >= 1.0e15) return trim(tprint("%", formatFloat(v, mode = .SCIENTIFIC, trailing_width = 8)));
    e := 0;     // the power of ten of the first digit, as in lv2/ttl.jai's ttl_number
    if a >= 1 {
        q := 10.0;
        while a >= q { q *= 10; e += 1; }
    } else if a > 0 {
        q := 1.0;
        while q > a { q /= 10; e -= 1; }
    }
    text := trim(tprint("%", formatFloat(v, trailing_width = max(8 - e, 0), zero_removal = .NO)));
    if contains(text, ".") {
        while text[text.count - 1] == #char "0" text.count -= 1;
        if text[text.count - 1] == #char "." text.count -= 1;
    }
    if text == "-0" text = "0";
    return text;
} @UseResult

// Whether a preset sets this parameter. A meter is the plugin's own to write, and bypass stays as the user left it.
preset_sets :: (p: Param_Info) -> bool #no_context {
    return !(p.flags & .READ_ONLY) && !(p.flags & .BYPASS);
} @UseResult

// What `preset` gives the parameter at `index` of [Plugin_Class.params]. A run-time parameter has no field a preset
// could name, so its default.
preset_value :: (preset: Preset_Info, p: Param_Info, index: int) -> float64 #no_context {
    return ifx index < preset.values.count then preset.values[index] else p.default_value;
} @UseResult

// A preset's name as the end of a URI, LV2's: every byte but A-Z, a-z, 0-9 and -._~ percent-encoded, '%' too, so two
// names never give the same URI ("A B" is "A%20B", and "A%20B" is "A%2520B"). Temporary text.
preset_uri_name :: (name: string) -> string {
    HEX :: "0123456789ABCDEF";
    b: String_Builder;
    b.allocator = temp;
    for c: cast([] u8) name {
        unreserved := (c >= #char "A" && c <= #char "Z") || (c >= #char "a" && c <= #char "z") || (c >= #char "0" && c <= #char "9") || c == #char "-" || c == #char "." || c == #char "_" || c == #char "~";
        if unreserved {
            append(*b, c);
        } else {
            append(*b, #char "%");
            append(*b, HEX[c >> 4]);
            append(*b, HEX[c & 0xF]);
        }
    }
    return builder_to_string(*b,, temp);
} @UseResult

// The index of the preset named `name` in `presets`, or -1.
find_preset :: (presets: [] Preset_Info, name: string) -> int {
    for presets if it.name == name return it_index;
    return -1;
} @UseResult

// Loads preset `index`, as a host asks it to: every parameter it sets moves through [request_param], all at the same
// block, where the author's `event` hook hears of each. The host isn't told, as it asked: an adapter tells it what its
// format wants. An open editor ends any drag at its next pass. False if there's no such preset. On the main thread.
load_preset :: (instance: *Plugin_Instance, index: int) -> ok: bool {
    class := instance.class;
    if index < 0 || index >= class.presets.count return false;
    begin_request_batch(instance);
    for class.params if preset_sets(it) request_param(instance, it_index, preset_value(class.presets[index], it, it_index));
    end_request_batch(instance);
    instance.preset_loads += 1;
    return true;
}

#scope_file

// Stops the build if `preset` sets a field of `info` that isn't a parameter. Parameters are checked by the caller.
check_preset_fields :: (preset_name: string, info: *Type_Info_Struct, preset: *u8, defaults: *u8, prefix: string) {
    for member: info.members {
        if member.flags & .CONSTANT continue;
        is_param, is_group := false;
        for member.notes {
            if it == "Param" || begins_with(it, "Param(") is_param = true;
            if it == "Param_Group" || begins_with(it, "Param_Group(") is_group = true;
        }
        if is_param continue;
        name := tprint("%1%2", prefix, member.name);
        a := preset + member.offset_in_bytes;
        b := defaults + member.offset_in_bytes;
        t := member.type;
        if t.type == .STRUCT {
            check_preset_fields(preset_name, cast(*Type_Info_Struct) t, a, b, tprint("%.", name));
            continue;
        }
        if t.type == .ARRAY {
            array := cast(*Type_Info_Array) t;
            if array.array_type == .FIXED && array.element_type.type == .STRUCT {
                for 0..array.array_count - 1 {
                    at := it * array.element_type.runtime_size;
                    check_preset_fields(preset_name, cast(*Type_Info_Struct) array.element_type, a + at, b + at, tprint("%[%].", name, it));
                }
                continue;
            }
        }
        same := true;
        for 0..t.runtime_size - 1 if a[it] != b[it] { same = false; break; }
        assert(same, "audio-plugin: preset \"%\" sets %, which isn't a parameter; a preset is parameters only, and what save_state holds stays as it is", preset_name, name);
    }
}
