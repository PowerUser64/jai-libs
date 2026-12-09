// How C names become Jai names in this binding, shared by tools/generate.jai and tools/make_abi_check.jai so the ABI
// check maps each name the same way the generator did. `LV2UI_` becomes `UI_` and `LV2_` is dropped, at the start of
// an identifier: LV2_Atom_Sequence is Atom_Sequence, LV2_ATOM__Sequence is ATOM__Sequence, LV2UI_Descriptor is
// UI_Descriptor. Text inside string literals is left alone.

jai_name :: (c_name: string) -> string {
    if begins_with(c_name, "LV2UI_") return tprint("UI_%", slice(c_name, 6, c_name.count - 6));
    if begins_with(c_name, "LV2_") return slice(c_name, 4, c_name.count - 4);
    return c_name;
}

is_ident_char :: (c: u8) -> bool {
    return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
}

// Every identifier in `text` through [jai_name], outside string literals.
rename_identifiers :: (text: string) -> string {
    b: String_Builder;
    i := 0;
    in_string := false;
    while i < text.count {
        c := text[i];
        if in_string {
            append(*b, c);
            if c == #char "\\" && i + 1 < text.count { append(*b, text[i + 1]); i += 2; continue; }
            if c == #char "\"" in_string = false;
            i += 1;
            continue;
        }
        if c == #char "\"" { in_string = true; append(*b, c); i += 1; continue; }
        if is_ident_char(c) && (i == 0 || !is_ident_char(text[i - 1])) {
            start := i;
            while i < text.count && is_ident_char(text[i]) i += 1;
            append(*b, jai_name(slice(text, start, i - start)));
            continue;
        }
        append(*b, c);
        i += 1;
    }
    return builder_to_string(*b);
}

// The headers with types or constants, as vendor/include/lv2/all.h includes them.
HEADERS :: string.[
    "core/lv2.h", "atom/atom.h", "buf-size/buf-size.h", "data-access/data-access.h", "event/event.h",
    "instance-access/instance-access.h", "log/log.h", "midi/midi.h", "morph/morph.h", "options/options.h",
    "parameters/parameters.h", "patch/patch.h", "port-groups/port-groups.h", "port-props/port-props.h",
    "presets/presets.h", "resize-port/resize-port.h", "state/state.h", "time/time.h", "ui/ui.h", "units/units.h",
    "uri-map/uri-map.h", "urid/urid.h", "worker/worker.h",
];

// The URI macros of the headers, `#define NAME "text"` or `#define NAME OTHER "text"` (string literals and earlier
// macros, joined as C joins adjacent literals), in the order they appear: [c_name, value].
uri_macros :: (include_dir: string) -> [..] [2] string {
    File :: #import "File";
    result: [..] [2] string;
    for header: HEADERS {
        text, ok := File.read_entire_file(tprint("%/lv2/%", include_dir, header));
        assert(ok, "can't read %", header);
        for line_in: split(text, "\n") {
            line := trim(line_in);
            if !begins_with(line, "#define ") continue;
            rest := trim(slice(line, 8, line.count - 8));
            name_end := 0;
            while name_end < rest.count && is_ident_char(rest[name_end]) name_end += 1;
            if name_end < rest.count && rest[name_end] == #char "(" continue;   // a function-like macro
            name := slice(rest, 0, name_end);
            body := trim(slice(rest, name_end, rest.count - name_end));
            comment := find_index_from_left(body, "//");
            while comment >= 0 && inside_string(body, comment) comment = find_index_from_left(body, "//", comment + 2);
            if comment >= 0 body = trim(slice(body, 0, comment));
            if !body continue;
            value: String_Builder;
            ok := true;
            any_string := false;
            j := 0;
            while j < body.count {
                c := body[j];
                if c == #char " " || c == #char "\t" { j += 1; continue; }
                if c == #char "\"" {
                    close := j + 1;
                    while close < body.count && body[close] != #char "\"" close += 1;
                    if close >= body.count { ok = false; break; }
                    append(*value, slice(body, j + 1, close - j - 1));
                    any_string = true;
                    j = close + 1;
                } else if is_ident_char(c) {
                    start := j;
                    while j < body.count && is_ident_char(body[j]) j += 1;
                    word := slice(body, start, j - start);
                    found := false;
                    for result if it[0] == word { append(*value, it[1]); found = true; any_string = true; break; }
                    if !found { ok = false; break; }
                } else {
                    ok = false;
                    break;
                }
            }
            if !ok || !any_string continue;
            array_add(*result, .[name, builder_to_string(*value)]);
        }
    }
    return result;
}

inside_string :: (s: string, at: int) -> bool {
    quotes := 0;
    for 0..at - 1 if s[it] == #char "\"" quotes += 1;
    return quotes % 2 == 1;
}
