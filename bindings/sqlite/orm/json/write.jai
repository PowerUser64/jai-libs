// Values to text.

#scope_module

// The text so far, in temporary storage.
Json_Writer :: struct {
    data: *u8;
    count: int;
    allocated: int;
    depth: int;
    problem: string;     // The first one. What comes after it isn't written.
    problem_at: int;
}

write_value :: (w: *Json_Writer, value: *$T, $enums: Json_Enums) {
    KIND :: #run json_kind(type_info(T));
    #if KIND == .BOOL {
        if value.* append_text(w, "true"); else append_text(w, "false");
    } else #if KIND == .INT {
        write_integer(w, value.*);
    } else #if KIND == .FLOAT {
        write_float(w, value.*);
    } else #if KIND == .STRING {
        write_string(w, value.*);
    } else #if KIND == .ENUM {
        // The names are the enum's own, so they need no escapes. Flags are always a number.
        info := type_info(T);
        #if enums != .NUMBERS {
            if !(info.enum_type_flags & .FLAGS) {
                raw := cast,no_check(s64) value.*;
                #insert #run enum_names_code(type_info(T), enums);
                for info.values {
                    if it != raw continue;
                    append_text(w, "\"");
                    append_text(w, NAMES[it_index]);
                    append_text(w, "\"");
                    return;
                }
                write_integer(w, raw);
                return;
            }
        }
        #if size_of(T) == 8 {
            if info.internal_type.signed write_integer(w, cast,no_check(s64) value.*); else write_integer(w, cast,no_check(u64) value.*);
        } else {
            write_integer(w, cast,no_check(s64) value.*);
        }
    } else #if KIND == .FIXED {
        write_items(w, cast(*type_of(value.*[0])) value, value.count, enums);
    } else #if KIND == .VIEW || KIND == .RESIZABLE {
        write_items(w, value.data, value.count, enums);
    } else #if KIND == .VARIANT {
        Base :: #run variant_base(type_info(T));
        write_value(w, cast(*Base) value, enums);
    } else #if KIND == .ANYTHING {
        write_any(w, value);
    } else #if KIND == .TABLE {
        write_table(w, value, enums);
    } else #if KIND == .STRUCT {
        #insert #run struct_writer_code(type_info(T));
    } else {
        #assert false "sqlite/orm: @json can't store this type";
    }
}

write_items :: (w: *Json_Writer, items: *$T, count: int, $enums: Json_Enums) {
    if !open_written(w) return;
    append_text(w, "[");
    for i: 0..count - 1 {
        if i append_text(w, ",");
        write_value(w, items + i, enums);
        if w.problem return;
    }
    append_text(w, "]");
    w.depth -= 1;
}

// The body of `write_value` for a struct. The keys are known while compiling, so each goes out in one piece with its
// punctuation.
struct_writer_code :: (info: *Type_Info_Struct) -> string {
    stored := checked_members(info);
    b: String_Builder;
    if stored.transparent {
        m := *stored.members[0];
        print_to_builder(*b, "write_value(w, *value.%, %);\n", m.path, enums_word(m.enums));
        return builder_to_string(*b);
    }

    written: [..] *Json_Member;
    for * stored.members if it.writes array_add(*written, it);

    append(*b, "if !open_written(w) return;\n");
    brace_with_key := written.count && written[0].skip_if == .NEVER;
    if !brace_with_key append_text_code(*b, "{");
    some := false;    // Whether a member has surely been written already.
    for m: written {
        if m.skip_if == .EMPTY print_to_builder(*b, "if !is_empty(*value.%) ", m.path);
        if m.skip_if == .NULL  print_to_builder(*b, "if value.%.kind != .NULL ", m.path);
        if m.skip_if == .ZERO  print_to_builder(*b, "if !is_zero(*value.%) ", m.path);
        append(*b, "{\n");
        before := ifx some then "," else ifx brace_with_key then "{" else "";
        if !before append(*b, "separate(w);\n");
        append_text_code(*b, tprint("%1%2:", before, quoted_json(m.keys[0])));
        print_to_builder(*b, "write_value(w, *value.%, %);\nif w.problem return;\n}\n", m.path, enums_word(m.enums));
        if m.skip_if == .NEVER some = true;
    }
    append_text_code(*b, "}");
    append(*b, "w.depth -= 1;\n");
    return builder_to_string(*b);
}

// `NAMES`, what an enum's values are called in JSON, in the order of its type info.
enum_names_code :: (info: *Type_Info_Enum, enums: Json_Enums) -> string {
    if !info.names.count return "NAMES: [0] string;";
    b: String_Builder;
    append(*b, "NAMES :: string.[");
    for info.names print_to_builder(*b, "%1%2", ifx it_index then ", " else "", quoted_jai(renamed_by_rule(it, RULE_OF_STYLE[cast(int) enums])));
    append(*b, "];\n");
    return builder_to_string(*b);
}

append_text_code :: (b: *String_Builder, text: string) {
    print_to_builder(b, "append_text(w, %);\n", quoted_jai(text));
}

// `text` as a string literal of the language. Anything unusual goes as \x, which both compilers read the same way.
quoted_jai :: (text: string) -> string {
    b: String_Builder;
    append(*b, "\"");
    for text {
        if it == #char "\"" || it == #char "\\" {
            append(*b, #char "\\");
            append(*b, it);
        } else if it < 0x20 || it >= 0x7f {
            print_to_builder(*b, "\\x%", formatInt(it, base = 16, minimum_digits = 2));
        } else {
            append(*b, it);
        }
    }
    append(*b, "\"");
    return builder_to_string(*b);
}

quoted_json :: (key: string) -> string {
    w: Json_Writer;
    write_string(*w, key);
    text: string;
    text.data = w.data;
    text.count = w.count;
    return text;
}

is_empty :: (value: *$T) -> bool {
    #if #run json_kind(type_info(T)) == .VARIANT {
        Base :: #run variant_base(type_info(T));
        return is_empty(cast(*Base) value);
    } else {
        return value.count == 0;
    }
}

// Negative zero counts, as it does for `==`.
is_zero :: (value: *$T) -> bool {
    KIND :: #run json_kind(type_info(T));
    #if KIND == .VARIANT {
        Base :: #run variant_base(type_info(T));
        return is_zero(cast(*Base) value);
    } else #if KIND == .BOOL {
        return !value.*;
    } else #if KIND == .ENUM {
        return cast,no_check(s64) value.* == 0;
    } else {
        return value.* == 0;
    }
}

variant_base :: (t: *Type_Info) -> Type {
    variant := cast(*Type_Info_Variant) t;
    return (cast(*Type) *variant.variant_of).*;
}

open_written :: (w: *Json_Writer) -> bool {
    if w.problem return false;
    if w.depth == JSON_MAX_DEPTH {
        write_failed(w, tprint("nested deeper than % levels, so it couldn't be read back", JSON_MAX_DEPTH));
        return false;
    }
    w.depth += 1;
    return true;
}

write_failed :: (w: *Json_Writer, problem: string) {
    if w.problem return;
    w.problem = problem;
    w.problem_at = w.count;
}

// A comma, unless the object is still empty.
separate :: (w: *Json_Writer) {
    if w.data[w.count - 1] != #char "{" append_text(w, ",");
}

append_text :: (w: *Json_Writer, text: string) {
    make_room(w, text.count);
    memcpy(w.data + w.count, text.data, text.count);
    w.count += text.count;
}

make_room :: inline (w: *Json_Writer, count: int) {
    if w.count + count > w.allocated grow_text(w, count);
}

grow_text :: (w: *Json_Writer, count: int) {
    wanted := max(w.count + count, w.allocated * 2, 256);
    data := cast(*u8) alloc(wanted,, temp);
    if w.count memcpy(data, w.data, w.count);
    w.data = data;
    w.allocated = wanted;
}

write_integer :: (w: *Json_Writer, value: $I) {
    digits: [20] u8 = ---;    // With a sign: the longest number without one has 20, and the longest with one 19.
    i := 20;
    left: u64 = cast,no_check(u64) value;
    if value < 0 left = 0 - left;
    while true {
        i -= 1;
        digits[i] = cast(u8) (#char "0" + left % 10);
        left /= 10;
        if !left break;
    }
    if value < 0 {
        i -= 1;
        digits[i] = #char "-";
    }
    text: string;
    text.data = *digits[i];
    text.count = 20 - i;
    append_text(w, text);
}

// Control characters are escaped, with the short forms where JSON has them. Everything else goes as it is, apart from bytes
// that aren't UTF-8, each of which becomes U+FFFD.
write_string :: (w: *Json_Writer, s: string) {
    HEX :: "0123456789abcdef";
    make_room(w, s.count + 2 + 8);    // The fast loop may write 7 bytes too many.
    out := w.data + w.count;
    out.* = #char "\"";
    out += 1;
    i := 0;
    while i < s.count {
        while i < s.count {
            left := s.count - i;
            eight: u64 = 0x2020202020202020;
            if left >= 8 eight = (cast(*u64) (s.data + i)).*; else memcpy(*eight, s.data + i, left);
            if needs_a_look(eight) break;
            (cast(*u64) out).* = eight;
            left = min(left, 8);
            out += left;
            i += left;
        }
        if i == s.count break;
        c := s[i];
        if c >= 0x20 && c < 0x80 && c != #char "\"" && c != #char "\\" {
            out.* = c;
            out += 1;
            i += 1;
            continue;
        }
        if c >= 0x80 {
            length := utf8_length(s.data + i, s.count - i);
            if length {
                for 0..length - 1 { out[it] = s[i + it]; }
                out += length;
                i += length;
                continue;
            }
        }

        // It grows: a byte turns into six at most.
        w.count = out - w.data;
        make_room(w, 6 + (s.count - i) + 1 + 8);
        out = w.data + w.count;
        i += 1;
        if c >= 0x80 {
            out[0] = 0xef;
            out[1] = 0xbf;
            out[2] = 0xbd;
            out += 3;
            continue;
        }
        out[0] = #char "\\";
        short: u8 = 0;
        if c == {
            case #char "\""; short = #char "\"";
            case #char "\\"; short = #char "\\";
            case 8;          short = #char "b";
            case 9;          short = #char "t";
            case 10;         short = #char "n";
            case 12;         short = #char "f";
            case 13;         short = #char "r";
        }
        if short {
            out[1] = short;
            out += 2;
        } else {
            out[1] = #char "u";
            out[2] = #char "0";
            out[3] = #char "0";
            out[4] = HEX[c >> 4];
            out[5] = HEX[c & 15];
            out += 6;
        }
    }
    out.* = #char "\"";
    w.count = out + 1 - w.data;
}

// Whether any of eight bytes is a control character, a quote, a backslash or not ASCII. It may also say so when none is.
needs_a_look :: inline (eight: u64) -> bool {
    ONES  : u64 : 0x0101010101010101;
    HIGHS : u64 : 0x8080808080808080;
    quotes      := eight ^ (ONES * 0x22);
    backslashes := eight ^ (ONES * 0x5c);
    found := (eight - ONES * 0x20) | (quotes - ONES) | (backslashes - ONES) | eight;
    return (found & HIGHS) != 0;
}

// How many bytes the UTF-8 sequence at `p` takes, or 0 if it isn't one: cut short, too long for its character, a surrogate,
// or beyond U+10FFFF. For a byte that isn't ASCII.
utf8_length :: (p: *u8, left: int) -> int {
    continues :: inline (c: u8) -> bool { return (c & 0xc0) == 0x80; }
    c := p[0];
    if c < 0xc2 || c > 0xf4 return 0;
    if c < 0xe0 {
        if left < 2 || !continues(p[1]) return 0;
        return 2;
    }
    if c < 0xf0 {
        if left < 3 || !continues(p[1]) || !continues(p[2]) return 0;
        if c == 0xe0 && p[1] < 0xa0 return 0;
        if c == 0xed && p[1] >= 0xa0 return 0;
        return 3;
    }
    if left < 4 || !continues(p[1]) || !continues(p[2]) || !continues(p[3]) return 0;
    if c == 0xf0 && p[1] < 0x90 return 0;
    if c == 0xf4 && p[1] >= 0x90 return 0;
    return 4;
}

// ---- Places --------------------------------------------------------------------------------------------------------

// The path to what starts `at` bytes into `text`, such as `prefs.windows[2].title`, worked out again from the start: nothing
// keeps track of it on the way there. The text before `at` is well formed, whatever comes after.
describe_place :: (text: string, at: int, name: string) -> string {
    Level :: struct {
        is_array: bool;
        index: int;
        key: string;
        in_value: bool;    // Past the colon, and not yet past the value.
    }
    levels: [JSON_MAX_DEPTH + 1] Level;
    count := 0;
    i := 0;
    while i < at {
        c := text[i];
        top := ifx count then *levels[count - 1] else null;
        if c == {
            case #char "{"; #through;
            case #char "[";
                if count == levels.count break;
                levels[count] = .{is_array = c == #char "[", in_value = c == #char "["};
                count += 1;
            case #char "}"; #through;
            case #char "]";
                if count count -= 1;
                if count levels[count - 1].in_value = false;
            case #char ",";
                if top {
                    top.index += 1;
                    top.in_value = top.is_array;
                }
            case #char ":";
                if top top.in_value = true;
            case #char "\"";
                start := i + 1;
                i += 1;
                while i < at && text[i] != #char "\"" i += ifx text[i] == #char "\\" then 2 else 1;
                if i >= at break;
                if top {
                    if top.is_array || top.in_value top.in_value = false;
                    else top.key = slice(text, start, i - start);
                }
            case;
                if c <= 0x20 {
                    i += 1;
                    continue;
                }
                // A number or a word. What follows it is no longer in it.
                while i < text.count && text[i] > 0x20 && text[i] != #char "," && text[i] != #char "]" && text[i] != #char "}" i += 1;
                if i <= at && top top.in_value = false;
                continue;
        }
        i += 1;
    }

    b: String_Builder;
    b.allocator = temp;
    append(*b, name);
    for 0..count - 1 {
        level := *levels[it];
        // A level above another is always inside a value. At the last one, a finished value isn't the place any more.
        if it == count - 1 && !level.in_value break;
        if level.is_array {
            print_to_builder(*b, "[%]", level.index);
            continue;
        }
        if it || name append(*b, ".");
        key := shortened(level.key);
        if is_plain_key(key) append(*b, key);
        else print_to_builder(*b, "\"%\"", key);
    }
    place := builder_to_string(*b,, temp);
    return ifx place then place else "the value";
}
