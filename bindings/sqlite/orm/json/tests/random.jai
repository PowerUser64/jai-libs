// Random values and random JSON, for json.jai and compare.jai. Every run has the same ones.

Ours :: #import,dir "..";
Orm_Json :: Ours.Orm_Json;
#import "Hash_Table";
#import "sqlite";

Random :: struct { state: u64; }

next :: (r: *Random) -> u64 {
    r.state += 0x9e3779b97f4a7c15;
    z := r.state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

below :: (r: *Random, count: int) -> int {
    return cast(int) (next(r) % cast(u64) count);
}

one_in :: (r: *Random, count: int) -> bool { return below(r, count) == 0; }

random_float :: (r: *Random) -> float64 {
    value: float64;
    if below(r, 8) == {
        case 0; value = cast(float64) (below(r, 2001) - 1000);
        case 1; value = cast(float64) (below(r, 200001) - 100000) / 100.0;
        case 2; value = cast(float64) cast,no_check(s64) next(r);
        case 3; // Around a power of two, where the gaps between floats change.
            bits := (cast(u64) below(r, 2046)) << 52;
            bits += cast(u64) below(r, 5) - 2;
            value = (cast(*float64) *bits).*;
        case 4; // Subnormal.
            bits := next(r) >> (12 + below(r, 52));
            value = (cast(*float64) *bits).*;
        case 5; value = 0;
        case;
            bits := next(r);
            value = (cast(*float64) *bits).*;
    }
    bits := (cast(*u64) *value).*;
    if (bits >> 52) & 0x7ff == 0x7ff value = 1.5;    // NaN and infinity have tests of their own.
    if one_in(r, 4) value = -value;
    return value;
}

random_string :: (r: *Random) -> string {
    b: String_Builder;
    b.allocator = temp;
    kind := below(r, 6);
    count := ifx one_in(r, 10) then below(r, 200) else below(r, 20);
    for 1..count {
        code: u32;
        if kind == {
            case 0; append(*b, cast(u8) below(r, 256));    // Mostly not UTF-8.
                continue;
            case 1; code = cast(u32) below(r, 0x30);
            case 2; code = cast(u32) below(r, 0x900);
            case 3; code = cast(u32) below(r, 0x110000);
                if code >= 0xd800 && code < 0xe000 code = 0x1f600;
            case; code = cast(u32) (0x20 + below(r, 0x5f));
        }
        append_character(*b, code);
    }
    return builder_to_string(*b,, temp);
}

append_character :: (b: *String_Builder, code: u32) {
    bytes: [4] u8;
    count := 1;
    if code < 0x80 bytes[0] = xx code;
    else if code < 0x800 {
        bytes[0] = xx (0xc0 | (code >> 6));
        count = 2;
    } else if code < 0x10000 {
        bytes[0] = xx (0xe0 | (code >> 12));
        count = 3;
    } else {
        bytes[0] = xx (0xf0 | (code >> 18));
        count = 4;
    }
    for 1..count - 1 bytes[it] = xx (0x80 | ((code >> ((count - 1 - it) * 6)) & 0x3f));
    for 0..count - 1 append(b, bytes[it]);
}

// A number as JSON has them, of any size, in any spelling.
random_number :: (r: *Random) -> string {
    if one_in(r, 3) return tprint("%", cast,no_check(s64) next(r) >> below(r, 64));
    b: String_Builder;
    b.allocator = temp;
    if one_in(r, 3) append(*b, "-");
    if one_in(r, 4) append(*b, "0"); else {
        append(*b, #char "1" + cast(u8) below(r, 9));
        for 1..below(r, 30) append(*b, #char "0" + cast(u8) below(r, 10));
    }
    if one_in(r, 2) {
        append(*b, ".");
        for 0..below(r, 12) append(*b, #char "0" + cast(u8) below(r, 10));
    }
    if one_in(r, 3) print_to_builder(*b, "%1%2%3", ifx one_in(r, 2) then "e" else "E", string.["", "+", "-"][below(r, 3)], below(r, 500));
    return builder_to_string(*b,, temp);
}

random_key :: (r: *Random) -> string {
    return ifx one_in(r, 12) then "" else ifx one_in(r, 6) then random_text(r) else tprint("k%", below(r, 12));
}

// Text that is UTF-8, so that it comes back as it was.
random_text :: (r: *Random) -> string {
    while true {
        text := random_string(r);
        good := true;
        i := 0;
        while i < text.count {
            length := 1;
            if text[i] >= 0x80 {
                length = 0;
                if text[i] >= 0xc2 && text[i] < 0xe0 length = 2;
                if text[i] >= 0xe0 && text[i] < 0xf0 length = 3;
                if text[i] >= 0xf0 && text[i] < 0xf5 length = 4;
                for 1..length - 1 if i + it >= text.count || (text[i + it] & 0xc0) != 0x80 length = 0;
                if length == 3 && ((text[i] == 0xe0 && text[i + 1] < 0xa0) || (text[i] == 0xed && text[i + 1] >= 0xa0)) length = 0;
                if length == 4 && ((text[i] == 0xf0 && text[i + 1] < 0x90) || (text[i] == 0xf4 && text[i + 1] >= 0x90)) length = 0;
            }
            if !length good = false;
            i += max(length, 1);
        }
        if good return text;
    }
    return "";
}

// Any JSON. Members of the same name happen.
random_json :: (r: *Random, depth := 0) -> Orm_Json {
    out: Orm_Json;
    out.items.allocator = temp;
    if below(r, ifx depth > 4 then 4 else 7) == {
        case 0; out.kind = .NULL;
        case 1; out.kind = .BOOL;   out.boolean = one_in(r, 2);
        case 2; out.kind = .NUMBER; out.text = random_number(r);
        case 3; out.kind = .STRING; out.text = random_text(r);
        case 4; #through;
        case 5;
            out.kind = .OBJECT;
            for 1..below(r, 5) {
                item := random_json(r, depth + 1);
                item.key = random_key(r);
                array_add(*out.items, item);
            }
        case 6;
            out.kind = .ARRAY;
            for 1..below(r, 5) array_add(*out.items, random_json(r, depth + 1));
    }
    return out;
}

// The tables that random structs can have. How a table is laid out is its own business, so type info is no help with them.
Pair :: struct { a: int; b: string; }
TABLE_TYPES :: string.["int", "string", "float64", "bool", "[] string", "Orm_Json", "Pair", "Table(string, int)"];

#insert #run -> string {
    b: String_Builder;
    append(*b, "fill_table :: (r: *Random, type: *Type_Info, p: *void) -> bool {\n");
    for TABLE_TYPES print_to_builder(*b, "    if type == type_info(Table(string, %1)) { fill_one_table(r, cast(*Table(string, %1)) p); return true; }\n", it);
    append(*b, "    return false;\n}\nsame_table :: (type: *Type_Info, a: *void, b: *void) -> is_table: bool, same: bool {\n");
    for TABLE_TYPES print_to_builder(*b, "    if type == type_info(Table(string, %1)) return true, same_tables(cast(*Table(string, %1)) a, cast(*Table(string, %1)) b);\n", it);
    append(*b, "    return false, false;\n}\n");
    return builder_to_string(*b);
};

fill_one_table :: (r: *Random, table: *Table(string, $V)) {
    push_allocator(temp);
    table.* = .{};
    for 1..below(r, ifx one_in(r, 20) then 60 else 6) {
        value: V;
        fill(r, type_info(V), *value, 3);
        table_set(table, ifx one_in(r, 8) then random_text(r) else tprint("key%", below(r, 1000)), value);
    }
}

same_tables :: (a: *Table(string, $V), b: *Table(string, V)) -> bool {
    if a.count != b.count return false;
    for * value, key: a {
        other := table_find_pointer(b, key);
        if !other || !same(type_info(V), value, other) return false;
    }
    return true;
}

fill :: (r: *Random, type: *Type_Info, p: *void, depth := 0) {
    if type == type_info(Orm_Json) {
        (cast(*Orm_Json) p).* = random_json(r, depth);
        return;
    }
    if fill_table(r, type, p) return;
    if type.type == {
        case .BOOL; (cast(*bool) p).* = one_in(r, 2);
        case .INTEGER;
            bits := next(r) >> below(r, 64);
            if one_in(r, 8) bits = ~cast(u64) 0;
            if one_in(r, 8) bits = (cast(u64) 1) << (type.runtime_size * 8 - 1);
            if one_in(r, 4) bits = 0;
            memcpy(p, *bits, type.runtime_size);
        case .FLOAT;
            value := random_float(r);
            if type.runtime_size == 8 { (cast(*float64) p).* = value; }
            else {
                bits := cast(u32) (next(r) >> 32);
                small := (cast(*float32) *bits).*;
                if (bits >> 23) & 0xff == 0xff || one_in(r, 3) small = cast(float32) (below(r, 20000) - 10000) / 8;
                (cast(*float32) p).* = small;
            }
        case .STRING; (cast(*string) p).* = ifx one_in(r, 5) then "" else random_string(r);
        case .ENUM;
            info := cast(*Type_Info_Enum) type;
            value := info.values[below(r, info.values.count)];
            if info.enum_type_flags & .FLAGS value = cast,no_check(s64) next(r);
            if one_in(r, 12) value = below(r, 100);    // Perhaps without a name.
            memcpy(p, *value, type.runtime_size);
        case .STRUCT;
            for (cast(*Type_Info_Struct) type).members {
                if !(it.flags & .CONSTANT) fill(r, it.type, (cast(*u8) p) + it.offset_in_bytes, depth + 1);
            }
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            size := info.element_type.runtime_size;
            if info.array_type == .FIXED {
                for 0..info.array_count - 1 fill(r, info.element_type, (cast(*u8) p) + it * size, depth + 1);
                return;
            }
            count := below(r, ifx depth > 4 then 2 else 5);
            view := cast(*[] u8) p;
            view.count = count;
            view.data = null;
            if count {
                view.data = cast(*u8) alloc(count * size,, temp);
                memset(view.data, 0, count * size);
            }
            for 0..count - 1 fill(r, info.element_type, view.data + it * size, depth + 1);
            if info.array_type == .RESIZABLE {
                resizable := cast(*Resizable_Array) p;
                resizable.allocated = count;
                resizable.allocator = temp;
            }
    }
}

// Whether two values are the same, floats by their bits. Any NaN is the same as another.
same :: (type: *Type_Info, a: *void, b: *void) -> bool {
    is_table, equal := same_table(type, a, b);
    if is_table return equal;
    if type.type == {
        case .STRING; return (cast(*string) a).* == (cast(*string) b).*;
        case .FLOAT;
            if memcmp(a, b, type.runtime_size) == 0 return true;
            if type.runtime_size == 8 return !((cast(*float64) a).* == (cast(*float64) a).*) && !((cast(*float64) b).* == (cast(*float64) b).*);
            return !((cast(*float32) a).* == (cast(*float32) a).*) && !((cast(*float32) b).* == (cast(*float32) b).*);
        case .STRUCT;
            for (cast(*Type_Info_Struct) type).members {
                if it.flags & .CONSTANT continue;
                if !same(it.type, (cast(*u8) a) + it.offset_in_bytes, (cast(*u8) b) + it.offset_in_bytes) return false;
            }
            return true;
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            size := info.element_type.runtime_size;
            x := cast(*u8) a;
            y := cast(*u8) b;
            count := info.array_count;
            if info.array_type != .FIXED {
                count = (cast(*[] u8) a).count;
                if count != (cast(*[] u8) b).count return false;
                x = (cast(*[] u8) a).data;
                y = (cast(*[] u8) b).data;
            }
            for 0..count - 1 if !same(info.element_type, x + it * size, y + it * size) return false;
            return true;
    }
    return memcmp(a, b, type.runtime_size) == 0;
}

// ---- Damage --------------------------------------------------------------------------------------------------------

SCALARS :: string.["null", "true", "false", "0", "-0", "-1", "1", "5", "255", "256", "-128", "-129", "65536", "4294967296", "9223372036854775807",
    "9223372036854775808", "-9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616", "1.0", "1e2",
    "1E+2", "0.1", "-0.0", "1e400", "-1e400", "1e-400", "3.4028235e38", "3.4028236e38", "2.2250738585072011e-308", "\"\"", "\"A\"", "\"DARK\"",
    "\"\\u0041\"", "\"\\ud83d\\ude00\"", "\"\\ud83d\"", "\"\\ude00x\"", "\"\\\\\\\"\\/\\b\\f\\n\\r\\t\"", "\"a\\u0000b\"", "\"\\x\"", "\"\\u00g0\"",
    "[]", "{}", "[[]]", "[1,2]", "{\"a\":[{}]}", "01", "1.", ".5", "+1", "1e", "-", "nul", "NaN", "Infinity", "'a'", "\"\xff\"", "\"\x01\"",
    "\"\xed\xa0\x80\"", "//x", ",", ":", "{", "}", "[", "]", "\""];

// `text` with a few tokens changed, so that it's often still JSON, or a few bytes.
damaged :: (r: *Random, text: string) -> string {
    if one_in(r, 4) {
        out := copy_string(text,, temp);
        if !out return out;
        if one_in(r, 2) out.count = below(r, out.count + 1);
        else for 0..below(r, 3) out[below(r, out.count)] = cast(u8) ifx one_in(r, 2) then below(r, 256) else cast(int) text[below(r, text.count)];
        return out;
    }

    tokens: [..] string;
    tokens.allocator = temp;
    i := 0;
    while i < text.count {
        start := i;
        c := text[i];
        i += 1;
        if c == #char "\"" {
            while i < text.count && text[i] != #char "\"" i += ifx text[i] == #char "\\" then 2 else 1;
            i = min(i + 1, text.count);
        } else if !is_punctuation(c) {
            while i < text.count && !is_punctuation(text[i]) && text[i] != #char "\"" i += 1;
        }
        array_add(*tokens, slice(text, start, i - start));
    }
    if !tokens.count return text;

    for 0..below(r, 3) {
        at := below(r, tokens.count);
        if below(r, 9) == {
            case 0; tokens[at] = "";
            case 1; tokens[at] = SCALARS[below(r, SCALARS.count)];
            case 2; tokens[at] = tprint("% \t\r\n %", tokens[at], ifx one_in(r, 2) then " " else "");
            case 3; // Takes out a member, and the comma before or after.
                for at..min(at + 3, tokens.count - 1) tokens[it] = "";
            case 4; // Puts in a key nobody has.
                for at..tokens.count - 1 if tokens[it] == "{" {
                    tokens[it] = tprint("{\"nobody's\":%1%2", SCALARS[below(r, SCALARS.count)], ifx one_in(r, 10) then "" else ",");
                    break;
                }
            case 5; // Says a member twice.
                end := min(at + 4, tokens.count);
                b: String_Builder;
                b.allocator = temp;
                for at..end - 1 append(*b, tokens[it]);
                tokens[at] = tprint("%1%2", builder_to_string(*b,, temp), tokens[at]);
            case 6;
                other := below(r, tokens.count);
                tokens[at], tokens[other] = tokens[other], tokens[at];
            case 7; // A scalar for a scalar.
                for at..tokens.count - 1 if tokens[it] && !is_punctuation(tokens[it][0]) {
                    tokens[it] = SCALARS[below(r, 42)];
                    break;
                }
            case 8; // Spells a key with escapes.
                for at..tokens.count - 1 if tokens[it].count > 2 && tokens[it][0] == #char "\"" && tokens[it][1] >= #char "a" && tokens[it][1] <= #char "z" {
                    tokens[it] = tprint("\"\\u00%1%2", formatInt(tokens[it][1], base = 16), slice(tokens[it], 2, tokens[it].count - 2));
                    break;
                }
        }
    }
    b: String_Builder;
    b.allocator = temp;
    for tokens append(*b, it);
    return builder_to_string(*b,, temp);
}

is_punctuation :: (c: u8) -> bool {
    return c == #char "{" || c == #char "}" || c == #char "[" || c == #char "]" || c == #char "," || c == #char ":";
}
