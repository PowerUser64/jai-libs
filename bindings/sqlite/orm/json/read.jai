// Text to values. Strict JSON (RFC 8259), and nothing is trusted: the text may come from anywhere.

#scope_module

// Reads a copy of the text in temporary storage, which ends in zeros. A zero is never part of JSON outside a string, and ends
// one, so every loop stops there without looking at the length. Strings are unescaped where they are, since an escape is never
// shorter than its character, and the values borrow them.
Json_Reader :: struct {
    at: *u8;
    start: *u8;
    end: *u8;
    depth: int;
    value_at: *u8;     // Of the number just read.
    key: string;       // Of the member `next_member` went to.
    key_at: *u8;
    problem: string;
    problem_at: int;
}

start_reading :: (r: *Json_Reader, text: string) {
    r.start = cast(*u8) alloc(text.count + ZEROS_AFTER,, temp);
    memcpy(r.start, text.data, text.count);
    memset(r.start + text.count, 0, ZEROS_AFTER);
    r.at = r.start;
    r.end = r.start + text.count;
}

ZEROS_AFTER :: 16;    // Strings are looked at eight bytes at a time.

// `out` holds its defaults, and members the text leaves out keep them.
read_value :: (r: *Json_Reader, out: *$T, $enums: Json_Enums) -> bool {
    KIND :: #run json_kind(type_info(T));
    #if KIND == .BOOL {
        skip_space(r);
        if r.at.* == #char "t" {
            out.* = true;
            return read_word(r, "true");
        }
        if r.at.* == #char "f" {
            out.* = false;
            return read_word(r, "false");
        }
        return wrong_kind(r, "true or false");
    } else #if KIND == .INT {
        negative, size, huge := read_integer(r, "an integer");
        if r.problem return false;
        if huge || !integer_fits(negative, size, size_of(T), type_info(T).signed) return out_of_range(r, T);
        out.* = cast,no_check(T) (ifx negative then 0 - size else size);
        return true;
    } else #if KIND == .FLOAT {
        skip_space(r);
        if r.at.* == #char "n" {
            zero: T = 0;
            out.* = zero / zero;    // What a NaN is written as.
            return read_word(r, "null");
        }
        return read_float(r, out);
    } else #if KIND == .STRING {
        skip_space(r);
        if r.at.* != #char "\"" return wrong_kind(r, "a string");
        text, ok := read_string(r);
        out.* = text;
        return ok;
    } else #if KIND == .ENUM {
        info := type_info(T);
        skip_space(r);
        flags := (info.enum_type_flags & .FLAGS) != 0;
        by_name := enums != .NUMBERS && !flags;
        if by_name && r.at.* == #char "\"" {
            start := r.at;
            name, ok := read_string(r);
            if !ok return false;
            #insert #run enum_names_code(type_info(T), enums);
            for NAMES {
                if it != name continue;
                out.* = cast,no_check(T) info.values[it_index];
                return true;
            }
            return fail(r, start, tprint("% has no value named \"%\"", T, shortened(name)));
        }
        // A value without a name is written as its number, and one of 64 bits always as if it had a sign.
        negative, size, huge := read_integer(r, ifx by_name then "a name" else "an integer");
        if r.problem return false;
        signed := info.internal_type.signed || (negative && size_of(T) == 8 && !flags);
        if huge || !integer_fits(negative, size, size_of(T), signed) return out_of_range(r, T);
        out.* = cast,no_check(T) (ifx negative then 0 - size else size);
        return true;
    } else #if KIND == .FIXED {
        Item :: #run item_type(type_info(T));
        return read_fixed(r, cast(*Item) out, out.count, enums);
    } else #if KIND == .VIEW || KIND == .RESIZABLE {
        Item :: #run item_type(type_info(T));
        items, count, allocated, ok := read_items(r, Item, enums);
        out.data = items;
        out.count = count;
        #if KIND == .RESIZABLE {
            out.allocated = allocated;
            out.allocator = temp;
        }
        return ok;
    } else #if KIND == .VARIANT {
        Base :: #run variant_base(type_info(T));
        return read_value(r, cast(*Base) out, enums);
    } else #if KIND == .ANYTHING {
        return read_any(r, out);
    } else #if KIND == .TABLE {
        return read_table(r, out, enums);
    } else #if KIND == .STRUCT {
        #insert #run struct_reader_code(type_info(T));
    } else {
        #assert false "sqlite/orm: @json can't store this type";
    }
}

read_fixed :: (r: *Json_Reader, items: *$T, count: int, $enums: Json_Enums) -> bool {
    skip_space(r);
    start := r.at;
    if !open(r, #char "[", "an array") return false;
    i := 0;
    while next_item(r, i) {
        if i == count return fail(r, start, tprint("the array has more than % items", count));
        if !read_value(r, items + i, enums) return false;
        i += 1;
    }
    if r.problem return false;
    if i < count return fail(r, start, tprint("the array has % items, not %", i, count));
    return true;
}

read_items :: (r: *Json_Reader, $T: Type, $enums: Json_Enums) -> items: *T, count: int, allocated: int, ok: bool {
    items: *T;
    count := 0;
    allocated := 0;
    if !open(r, #char "[", "an array") return items, 0, 0, false;
    while next_item(r, count) {
        if count == allocated {
            allocated = max(allocated * 2, 4);
            grown := cast(*T) alloc(allocated * size_of(T),, temp);
            if count memcpy(grown, items, count * size_of(T));
            items = grown;
        }
        item: T;
        (items + count).* = item;
        if !read_value(r, items + count, enums) return items, count, allocated, false;
        count += 1;
    }
    return items, count, allocated, !r.problem;
}

item_type :: (t: *Type_Info) -> Type {
    array := cast(*Type_Info_Array) t;
    return type_of_info(array.element_type);
}

// The body of `read_value` for a struct.
struct_reader_code :: (info: *Type_Info_Struct) -> string {
    stored := checked_members(info);
    b: String_Builder;
    if stored.transparent {
        m := *stored.members[0];
        print_to_builder(*b, "return read_value(r, *out.%, %);\n", m.path, enums_word(m.enums));
        return builder_to_string(*b);
    }

    read: [..] *Json_Member;
    for * stored.members if it.reads array_add(*read, it);

    // Every member's own key, in the order they are written, and then the aliases.
    keys: [..] string;
    aliases: [..] struct { member: int; key: int; };
    for read array_add(*keys, it.keys[0]);
    for m, member_index: read {
        for i: 1..m.keys.count - 1 {
            array_add(*aliases, .{member_index, keys.count});
            array_add(*keys, m.keys[i]);
        }
    }

    words := (read.count + 63) / 64;
    if keys.count {
        append(*b, "KEYS :: string.[");
        for keys print_to_builder(*b, "%1%2", ifx it_index then ", " else "", quoted_jai(it));
        print_to_builder(*b, "];\nseen: [%] u64;\nguess := 0;\n", words);
    }
    append(*b, "if !open(r, #char \"{\", \"an object\") return false;\ncount := 0;\nwhile next_member(r, count) {\ncount += 1;\n");
    if keys.count {
        // Text written here has the members in order, so the first guess is nearly always right.
        append(*b, "which := find_key(KEYS, r.key, guess);\nif which >= 0 guess = which + 1;\nif which == {\n");
        for m, member_index: read {
            print_to_builder(*b, "case %;", member_index);
            for aliases if it.member == member_index print_to_builder(*b, " #through;\ncase %;", it.key);
            print_to_builder(*b, "\nif !first_time(r, *seen[%], %) return false;\n", member_index / 64, member_index % 64);
            print_to_builder(*b, "if !read_value(r, *out.%, %) return false;\n", m.path, enums_word(m.enums));
        }
        append(*b, "case;\n");
    }
    if stored.deny_unknown print_to_builder(*b, "return unknown_key(r, %);\n", quoted_jai(struct_name(info)));
    else append(*b, "if !skip_value(r) return false;\n");
    if keys.count append(*b, "}\n");
    append(*b, "}\nif r.problem return false;\n");

    for word: 0..words - 1 {
        required: u64;
        for i: word * 64..min(word * 64 + 64, read.count) - 1 {
            if !read[i].has_default && read[i].skip_if == .NEVER required |= (cast(u64) 1) << (i % 64);
        }
        if required print_to_builder(*b, "if ~seen[%1] & 0x%2 return missing_key(r, KEYS, ~seen[%1] & 0x%2, %3);\n", word, formatInt(required, base = 16), word * 64);
    }
    for m, i: read {
        if m.skip_if == .NEVER continue;
        // Left out because it was empty, zero or null.
        print_to_builder(*b, "if !(seen[%] & 0x%) memset(*out.%, 0, size_of(type_of(out.%)));\n", i / 64, formatInt((cast(u64) 1) << (i % 64), base = 16), m.path, m.path);
    }
    append(*b, "return true;\n");
    return builder_to_string(*b);
}

find_key :: (keys: [] string, key: string, guess: int) -> int {
    if guess < keys.count && keys[guess] == key return guess;
    for keys if it == key return it_index;
    return -1;
}

first_time :: (r: *Json_Reader, seen: *u64, bit: u64) -> bool {
    mask := (cast(u64) 1) << bit;
    if seen.* & mask return fail(r, r.key_at, tprint("\"%\" is there twice", shortened(r.key)));
    seen.* |= mask;
    return true;
}

missing_key :: (r: *Json_Reader, keys: [] string, missing: u64, first: int) -> bool {
    for 0..63 {
        if missing & ((cast(u64) 1) << it) return fail(r, r.at - 1, tprint("\"%\" is missing", keys[first + it]));
    }
    return false;
}

unknown_key :: (r: *Json_Reader, name: string) -> bool {
    return fail(r, r.key_at, tprint("% has no \"%\"", name, shortened(r.key)));
}

// ---- Punctuation ---------------------------------------------------------------------------------------------------

skip_space :: inline (r: *Json_Reader) {
    while r.at.* == #char " " || r.at.* == #char "\n" || r.at.* == #char "\r" || r.at.* == #char "\t" r.at += 1;
}

open :: (r: *Json_Reader, bracket: u8, wanted: string) -> bool {
    skip_space(r);
    if r.at.* != bracket return wrong_kind(r, wanted);
    if r.depth == JSON_MAX_DEPTH return fail(r, r.at, tprint("nested deeper than % levels", JSON_MAX_DEPTH));
    r.depth += 1;
    r.at += 1;
    return true;
}

// Goes to the next item of an array that has had `count` of them. False at its end, or if `r.problem` says so.
next_item :: (r: *Json_Reader, count: int) -> bool {
    skip_space(r);
    c := r.at.*;
    if c == #char "]" {
        r.at += 1;
        r.depth -= 1;
        return false;
    }
    if !count return true;
    if c != #char "," {
        fail(r, r.at, tprint("expected `,` or `]`, not %", describe_byte(r)));
        return false;
    }
    r.at += 1;
    skip_space(r);
    if r.at.* != #char "]" return true;
    fail(r, r.at, "expected a value after the comma");
    return false;
}

// Goes to the value of the next member of an object, and sets `key`.
next_member :: (r: *Json_Reader, count: int) -> bool {
    skip_space(r);
    c := r.at.*;
    if c == #char "}" {
        r.at += 1;
        r.depth -= 1;
        return false;
    }
    if count {
        if c != #char "," {
            fail(r, r.at, tprint("expected `,` or `}`, not %", describe_byte(r)));
            return false;
        }
        r.at += 1;
        skip_space(r);
    }
    if r.at.* != #char "\"" {
        fail(r, r.at, tprint("expected a key in quotes, not %", describe_byte(r)));
        return false;
    }
    r.key_at = r.at;
    key, ok := read_string(r);
    if !ok return false;
    r.key = key;
    skip_space(r);
    if r.at.* != #char ":" {
        fail(r, r.at, tprint("expected `:` after \"%\", not %", shortened(key), describe_byte(r)));
        return false;
    }
    r.at += 1;
    return true;
}

read_word :: (r: *Json_Reader, word: string) -> bool {
    for 0..word.count - 1 {
        if r.at[it] != word[it] return fail(r, r.at, tprint("expected `%`", word));
    }
    r.at += word.count;
    return true;
}

// Any value, for a key that nothing here has.
skip_value :: (r: *Json_Reader) -> bool {
    skip_space(r);
    if r.at.* == {
        case #char "{";
            if !open(r, #char "{", "") return false;
            count := 0;
            while next_member(r, count) {
                if !skip_value(r) return false;
                count += 1;
            }
            return !r.problem;
        case #char "[";
            if !open(r, #char "[", "") return false;
            count := 0;
            while next_item(r, count) {
                if !skip_value(r) return false;
                count += 1;
            }
            return !r.problem;
        case #char "\"";
            _, ok := read_string(r);
            return ok;
        case #char "t"; return read_word(r, "true");
        case #char "f"; return read_word(r, "false");
        case #char "n"; return read_word(r, "null");
    }
    _, ok := read_number(r, "a value");
    return ok;
}

// ---- Strings -------------------------------------------------------------------------------------------------------

// The string that starts at `r.at`, in place.
read_string :: (r: *Json_Reader) -> string, bool {
    start := r.at + 1;
    from := start;
    to := start;    // Where the text goes: behind `from` once there was an escape.
    while true {
        while true {
            eight := (cast(*u64) from).*;
            if needs_a_look(eight) break;
            if to != from { (cast(*u64) to).* = eight; }
            from += 8;
            to += 8;
        }
        c := from.*;
        if c == #char "\"" {
            r.at = from + 1;
            text: string;
            text.data = start;
            text.count = to - start;
            return text, true;
        }
        if c == #char "\\" {
            from, to = unescape(r, from, to);
            if r.problem return "", false;
            continue;
        }
        if c < 0x20 {
            if from == r.end fail(r, r.at, "the string isn't closed");
            else fail(r, from, tprint("a control character (0x%) in a string has to be escaped", formatInt(c, base = 16, minimum_digits = 2)));
            return "", false;
        }
        length := 1;
        if c >= 0x80 {
            length = utf8_length(from, r.end - from);
            if !length {
                fail(r, from, "the string isn't UTF-8");
                return "", false;
            }
        }
        if to == from {
            from += length;
            to = from;
        } else for 1..length {
            to.* = from.*;
            from += 1;
            to += 1;
        }
    }
    return "", false;
}

unescape :: (r: *Json_Reader, from: *u8, to: *u8) -> *u8, *u8 {
    c: u8;
    if from[1] == {
        case #char "\""; c = #char "\"";
        case #char "\\"; c = #char "\\";
        case #char "/";  c = #char "/";
        case #char "b";  c = 8;
        case #char "f";  c = 12;
        case #char "n";  c = 10;
        case #char "r";  c = 13;
        case #char "t";  c = 9;
        case #char "u";
            unit, ok := read_hex(from + 2);
            if !ok {
                fail(r, from, "\\u needs four hexadecimal digits");
                return from, to;
            }
            code := unit;
            used := 6;
            if unit >= 0xd800 && unit < 0xe000 {
                // The second half of a pair has to follow the first.
                low: u32;
                paired := false;
                if unit < 0xdc00 && from[6] == #char "\\" && from[7] == #char "u" low, paired = read_hex(from + 8);
                if !paired || low < 0xdc00 || low >= 0xe000 {
                    fail(r, from, "half of a surrogate pair on its own");
                    return from, to;
                }
                code = 0x10000 + ((unit - 0xd800) << 10) + (low - 0xdc00);
                used = 12;
            }
            return from + used, to + put_utf8(to, code);
        case;
            if from + 1 == r.end fail(r, r.at, "the string isn't closed");
            else                 fail(r, from, "an unknown escape in a string");
            return from, to;
    }
    to.* = c;
    return from + 2, to + 1;
}

read_hex :: (p: *u8) -> u32, bool {
    value: u32;
    for 0..3 {
        c := p[it];
        digit: u32;
        if      c >= #char "0" && c <= #char "9" digit = c - #char "0";
        else if c >= #char "a" && c <= #char "f" digit = c - #char "a" + 10;
        else if c >= #char "A" && c <= #char "F" digit = c - #char "A" + 10;
        else return 0, false;
        value = value * 16 + digit;
    }
    return value, true;
}

put_utf8 :: (to: *u8, code: u32) -> int {
    if code < 0x80 {
        to[0] = cast(u8) code;
        return 1;
    }
    if code < 0x800 {
        to[0] = cast(u8) (0xc0 | (code >> 6));
        to[1] = cast(u8) (0x80 | (code & 0x3f));
        return 2;
    }
    if code < 0x10000 {
        to[0] = cast(u8) (0xe0 | (code >> 12));
        to[1] = cast(u8) (0x80 | ((code >> 6) & 0x3f));
        to[2] = cast(u8) (0x80 | (code & 0x3f));
        return 3;
    }
    to[0] = cast(u8) (0xf0 | (code >> 18));
    to[1] = cast(u8) (0x80 | ((code >> 12) & 0x3f));
    to[2] = cast(u8) (0x80 | ((code >> 6) & 0x3f));
    to[3] = cast(u8) (0x80 | (code & 0x3f));
    return 4;
}

// ---- Numbers -------------------------------------------------------------------------------------------------------

is_digit_byte :: inline (c: u8) -> bool { return c >= #char "0" && c <= #char "9"; }

// `size` without its sign. `huge` if it's beyond 64 bits.
read_integer :: (r: *Json_Reader, wanted: string) -> negative: bool, size: u64, huge: bool {
    skip_space(r);
    r.value_at = r.at;
    p := r.at;
    negative := p.* == #char "-";
    if negative p += 1;
    size: u64;
    huge := false;
    digits := p;
    while is_digit_byte(p.*) {
        digit := cast(u64) (p.* - #char "0");
        if size > 1844674407370955161 || (size == 1844674407370955161 && digit > 5) huge = true;
        size = size * 10 + digit;
        p += 1;
    }
    // Anything unusual goes to the general procedure, which knows what to say.
    unusual := p == digits || (digits.* == #char "0" && p - digits > 1) || p.* == #char "." || p.* == #char "e" || p.* == #char "E";
    if unusual {
        number, ok := read_number(r, wanted);
        if ok fail(r, r.value_at, tprint("expected %, not the number %", wanted, number_text(r)));
        return false, 0, false;
    }
    r.at = p;
    return negative, size, huge;
}

integer_fits :: (negative: bool, size: u64, bytes: int, signed: bool) -> bool {
    bits := bytes * 8;
    if signed {
        half := (cast(u64) 1) << (bits - 1);
        return ifx negative then size <= half else size < half;
    }
    if negative && size return false;
    return bytes == 8 || (size >> bits) == 0;
}

out_of_range :: (r: *Json_Reader, T: Type) -> bool {
    return fail(r, r.value_at, tprint("% doesn't fit in a %", number_text(r), T));
}

// The number just read, for a message.
number_text :: (r: *Json_Reader) -> string {
    text: string;
    text.data = r.value_at;
    text.count = r.at - r.value_at;
    return shortened(text);
}

// A number in its decimal parts: `digits` times ten to the `exponent`. `digits` has the first 19 that count, and `more` says
// whether any after those isn't zero.
Json_Number :: struct {
    negative: bool;
    digits: u64;
    exponent: int;
    more: bool;
    text: string;
    text_exponent: int;    // The one written after the e.
}

read_number :: (r: *Json_Reader, wanted: string) -> Json_Number, bool {
    n: Json_Number;
    skip_space(r);
    r.value_at = r.at;
    p := r.at;
    if p.* == #char "-" {
        n.negative = true;
        p += 1;
    }
    if !is_digit_byte(p.*) {
        if n.negative fail(r, r.value_at, "a digit has to follow the minus sign"); else wrong_kind(r, wanted);
        return n, false;
    }
    if p.* == #char "0" && is_digit_byte(p[1]) {
        fail(r, r.value_at, "a number can't start with a 0 and another digit");
        return n, false;
    }
    count := 0;
    while is_digit_byte(p.*) {
        if add_digit(*n, *count, p.*) n.exponent += 1;
        p += 1;
    }
    if p.* == #char "." {
        p += 1;
        if !is_digit_byte(p.*) {
            fail(r, r.value_at, "a digit has to follow the decimal point");
            return n, false;
        }
        while is_digit_byte(p.*) {
            if !add_digit(*n, *count, p.*) n.exponent -= 1;
            p += 1;
        }
    }
    if p.* == #char "e" || p.* == #char "E" {
        p += 1;
        minus := p.* == #char "-";
        if minus || p.* == #char "+" p += 1;
        if !is_digit_byte(p.*) {
            fail(r, r.value_at, "a digit has to follow the exponent's e");
            return n, false;
        }
        exponent := 0;
        while is_digit_byte(p.*) {
            // Enough to outweigh every digit of any text there's memory for.
            if exponent < 1_000_000_000_000_000 exponent = exponent * 10 + (p.* - #char "0");
            p += 1;
        }
        n.text_exponent = ifx minus then -exponent else exponent;
        n.exponent += n.text_exponent;
    }
    r.at = p;
    n.text.data = r.value_at;
    n.text.count = p - r.value_at;
    return n, true;
}

// Takes one more digit. True if there was no room for it.
add_digit :: inline (n: *Json_Number, count: *int, c: u8) -> bool {
    if count.* == 19 {
        if c != #char "0" n.more = true;
        return true;
    }
    n.digits = n.digits * 10 + (c - #char "0");
    if n.digits count.* += 1;
    return false;
}

read_float :: (r: *Json_Reader, out: *$F) -> bool {
    number, ok := read_number(r, "a number");
    if !ok return false;
    bits, finite := decimal_to_float(number, size_of(F) == 8);
    if !finite return out_of_range(r, F);
    #if size_of(F) == 8 {
        (cast(*u64) out).* = bits;
    } else {
        (cast(*u32) out).* = cast(u32) bits;
    }
    return true;
}

// ---- Messages ------------------------------------------------------------------------------------------------------

// Keeps the first problem, and returns false.
fail :: (r: *Json_Reader, at: *u8, problem: string) -> bool {
    if r.problem return false;
    r.problem = problem;
    r.problem_at = at - r.start;
    return false;
}

wrong_kind :: (r: *Json_Reader, wanted: string) -> bool {
    return fail(r, r.at, tprint("expected %, not %", wanted, describe_byte(r)));
}

// What starts at `r.at`.
describe_byte :: (r: *Json_Reader) -> string {
    c := r.at.*;
    if c == {
        case #char "\""; return "a string";
        case #char "{";  return "an object";
        case #char "[";  return "an array";
        case #char "t";  if starts_with_word(r, "true")  return "true";
        case #char "f";  if starts_with_word(r, "false") return "false";
        case #char "n";  if starts_with_word(r, "null")  return "null";
    }
    if r.at == r.end return "the end of the text";
    if c == #char "-" || is_digit_byte(c) return "a number";
    if c > 0x20 && c < 0x7f {
        text: string;
        text.data = r.at;
        text.count = 1;
        return tprint("`%`", text);
    }
    return tprint("the byte 0x%", formatInt(c, base = 16, minimum_digits = 2));
}

starts_with_word :: (r: *Json_Reader, word: string) -> bool {
    for 0..word.count - 1 if r.at[it] != word[it] return false;
    return true;
}

// Some of `text`, without half a character at its end. `text` is UTF-8.
shortened :: (text: string) -> string {
    LIMIT :: 64;
    if text.count <= LIMIT return text;
    short := slice(text, 0, LIMIT);
    while short.count && (text[short.count] & 0xc0) == 0x80 short.count -= 1;
    return tprint("%...", short);
}
