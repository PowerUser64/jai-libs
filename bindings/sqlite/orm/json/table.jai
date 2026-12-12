// `Table(string, T)` as an object. Everything goes through the Hash_Table module's own procedures, since how a table is laid out
// is its business, and may differ between compilers.

#scope_module

// In the order of the keys' bytes, so that the same content is always the same text. A table's own order depends on its size, and on what
// was put in first.
write_table :: (w: *Json_Writer, table: *$T, $enums: Json_Enums) {
    if !open_written(w) return;
    keys: [..] string;
    keys.allocator = temp;
    array_reserve(*keys, table.count);
    for value, key: table array_add(*keys, key);
    sort_strings(keys);
    append_text(w, "{");
    for key, i: keys {
        if i {
            if key == keys[i - 1] continue;    // `table_add` can put one in twice, and an object has room for one.
            append_text(w, ",");
        }
        if !is_utf8(key) {
            // Two of them would be one key, since what isn't UTF-8 can only be written as U+FFFD.
            write_failed(w, tprint("a key of the table isn't UTF-8: %", quoted_bytes(key)));
            return;
        }
        write_string(w, key);
        append_text(w, ":");
        write_value(w, table_find_pointer(table, key), enums);
        if w.problem return;
    }
    append_text(w, "}");
    w.depth -= 1;
}

// Of members with the same name, the last one counts.
read_table :: (r: *Json_Reader, table: *$T, $enums: Json_Enums) -> bool {
    if !open(r, #char "{", "an object") return false;
    Value :: type_of(table_find_pointer(table, "").*);
    count := 0;
    while next_member(r, count) {
        count += 1;
        key := r.key;
        value: Value;
        if !read_value(r, *value, enums) return false;
        push_allocator(temp);
        table_set(table, key, value);
    }
    return !r.problem;
}

is_table :: (t: *Type_Info) -> bool {
    if t.type != .STRUCT return false;
    source := type_info(Table(string, int)).polymorph_source_struct;
    return source && (cast(*Type_Info_Struct) t).polymorph_source_struct == source;
}

table_types :: (t: *Type_Info) -> key: *Type_Info, value: *Type_Info {
    info := cast(*Type_Info_Struct) t;
    type_at :: (info: *Type_Info_Struct, i: int) -> *Type_Info {
        return (cast(**Type_Info) *info.constant_storage[info.specified_parameters[i].offset_into_constant_storage]).*;
    }
    return type_at(info, 0), type_at(info, 1);
}

is_utf8 :: (text: string) -> bool {
    i := 0;
    while i < text.count {
        if text[i] < 0x80 { i += 1; continue; }
        length := utf8_length(text.data + i, text.count - i);
        if !length return false;
        i += length;
    }
    return true;
}

// The start of it, with what isn't plain ASCII as `\xff`.
quoted_bytes :: (text: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "\"");
    for 0..min(text.count, 40) - 1 {
        c := text[it];
        if c >= 0x20 && c < 0x7f append(*b, c);
        else print_to_builder(*b, "\\x%", formatInt(c, base = 16, minimum_digits = 2));
    }
    append(*b, ifx text.count > 40 then "...\"" else "\"");
    return builder_to_string(*b,, temp);
}

// A merge sort, as keys may come from anywhere, and no order of them should take long.
sort_strings :: (list: [] string) {
    if list.count < 2 return;
    from := list;
    to := NewArray(list.count, string,, temp);
    width := 1;
    while width < list.count {
        start := 0;
        while start < list.count {
            middle := min(start + width, list.count);
            end := min(start + 2 * width, list.count);
            a := start;
            b := middle;
            for start..end - 1 {
                if a < middle && (b == end || !comes_before(from[b], from[a])) {
                    to[it] = from[a];
                    a += 1;
                } else {
                    to[it] = from[b];
                    b += 1;
                }
            }
            start = end;
        }
        from, to = to, from;
        width *= 2;
    }
    if from.data != list.data for from list[it_index] = it;
}

comes_before :: (a: string, b: string) -> bool {
    order := memcmp(a.data, b.data, min(a.count, b.count));
    if order return order < 0;
    return a.count < b.count;
}
