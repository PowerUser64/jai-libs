// A filter has to find the rows that the same expression is true for in Jai, whatever a column's value looks like in SQLite: as JSON, as a
// name, as the bits of a u64, or as a float64 that is a float32.

Agree_Size  :: enum u8 { SMALL :: 3; LARGE :: 1; MIDDLE :: 2; }                // Neither the names nor the order here are the numbers' order.
Agree_Top   :: enum u64 { NONE; ONE; TOP :: 0x8000_0000_0000_0000; ALL :: 0xffff_ffff_ffff_ffff; }
Agree_Bits  :: enum_flags u64 { A; B; TOP :: 0x8000_0000_0000_0000; }
Agree_Ratio :: #type,distinct float32;

Agree_Inside :: struct {
    f: float32;
    g: float32;
    d: float64;
    n: s64;
    size: Agree_Size;
    number: Agree_Size; @json(as_number)
    top: Agree_Top;
    text: string;
    on: bool;
}

Agree :: struct @table(agrees) {
    id: s64; @primary_key
    f: float32;
    g: float32;
    ratio: Agree_Ratio;
    d: float64;
    n: s64;
    small: s8;
    size: Agree_Size;
    top: Agree_Top;
    bits: Agree_Bits;
    text: string;
    on: bool;

    v: Agree_Inside;         @json
    js_f: float32;           @json
    js_d: float64;           @json
    js_n: s64;               @json
    js_text: string;         @json
    js_on: bool;             @json
    js_small: u8;            @json
    js_size: Agree_Size;     @json
}

AGREE_FLOATS  :: float32.[0, 0.1, -0.1, 0.2, 0.3, 1.5, -3, 16777216, 4294967296, 1.0e-30, 3.4e38, 0.33333334, 1.1920929e-7];
AGREE_NUMBERS :: s64.[0, 9, 10, 100, -1, -10, 5, 0x7fff_ffff_ffff_ffff, -0x7fff_ffff_ffff_ffff, 16777217];
AGREE_TEXTS   :: string.["", "abc", "ab", "Z", "a", "\"", "10", "9", "true", "null", "\\n", "a\nb"];

agree_rows :: () -> [] Agree {
    rows := NewArray(60, Agree,, temp);
    for * rows {
        i := it_index;
        it.id = i + 1;
        it.f = AGREE_FLOATS[i % AGREE_FLOATS.count];
        it.g = AGREE_FLOATS[(i / 2) % AGREE_FLOATS.count];
        it.ratio = xx it.f;
        it.d = ifx i % 3 then cast(float64) it.f else 0.1;
        it.n = AGREE_NUMBERS[i % AGREE_NUMBERS.count];
        it.small = cast(s8) (i * 4 - 120);
        it.size = Agree_Size.[.SMALL, .LARGE, .MIDDLE][i % 3];
        it.top = Agree_Top.[.NONE, .ONE, .TOP, .ALL][i % 4];
        it.bits = Agree_Bits.[0, .A, .TOP, .A | .TOP, .B][i % 5];
        it.text = AGREE_TEXTS[i % AGREE_TEXTS.count];
        it.on = i % 2 == 0;
        it.v = .{it.f, it.g, it.d, it.n, it.size, it.size, it.top, it.text, it.on};
        it.js_f = it.f;
        it.js_d = it.d;
        it.js_n = it.n;
        it.js_text = it.text;
        it.js_on = it.on;
        it.js_small = cast(u8) (i * 4);
        it.js_size = it.size;
    }
    return rows;
}

agree_db :: (rows: [] Agree) -> Sqlite_Db {
    db := memory_db();
    create_table(db, Agree);
    err := insert_many(db, rows);
    assert(err.kind == .NONE, "%", err.message);
    return db;
}

// What is after `#code`, for #insert.
#import "Compiler";
#import "Sort";
Print :: #import "Program_Print";
inside_code :: (code: Code) -> Code {
    node := compiler_get_nodes(code);
    while node.kind == .DIRECTIVE_CODE node = (cast(*Code_Directive_Code) node).expression;
    return compiler_get_code(node);
}

code_text :: (code: Code) -> string {
    b: String_Builder;
    Print.print_expression(*b, compiler_get_nodes(inside_code(code)));
    return builder_to_string(*b);
}

place_text :: (call: Code) -> string {
    place := make_location(compiler_get_nodes(call));
    return tprint("%", place.line_number);
}

// The tests' `it` is the row in SQL and in Jai. On the official compiler an inserted `#code` doesn't see the `it` of a loop around the #insert
// (official compiler trial report, round 13, 2026-12-12, linux-x64), so all of it is text, for the test's own scope. A test calls what it needs t, db and rows.
agree_text :: (filter: Code, jai: Code, call: Code) -> string {
    return tprint(#string END
{
    agree_expected := 0;
    for rows { agree_holds: bool = %2; if agree_holds agree_expected += 1; }
    agree_found, agree_err := count(db, Agree, #code %1);
    agreed(t, agree_found, agree_expected, agree_err, filter_sql(Agree, #code %1), %3);
}
END, code_text(filter), code_text(jai), place_text(call));
}

order_text :: (value: Code, call: Code) -> string {
    return tprint(#string END
{
    agree_rows_sorted, agree_err := select(db, Agree, order_by = #code %1);
    defer free_rows(agree_rows_sorted);
    agreed(t, agree_rows_sorted.count, rows.count, agree_err, "", %2);
    for agree_i: 1..agree_rows_sorted.count - 1 {
        it := agree_rows_sorted[agree_i - 1];
        agree_before := %1;
        it = agree_rows_sorted[agree_i];
        agree_after := %1;
        if !in_order(t, agree_before <= agree_after, tprint(%3, agree_before, agree_after), %2) break;
    }
}
END, code_text(value), place_text(call), "\"% before %\"");
}

// For `#code`, as `ifx` isn't printed back as it was written on the official compiler (official compiler trial report, round 14, 2026-12-12, linux-x64).
magnitude :: (x: float32) -> float32 {
    if x < 0 return -x;
    return x;
}

agreed :: (t: *Test, found: int, expected: int, err: Sqlite_Error, sql: string, line: int) {
    place := #location();
    place.line_number = line;
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message, loc = place);
    expect_equal(found, expected, sql, loc = place);
}

in_order :: (t: *Test, ok: bool, message: string, line: int) -> bool {
    place := #location();
    place.line_number = line;
    return expect(ok, message, loc = place);
}

// How many rows `filter` finds, and for how many of them it's true in Jai.
agree :: (t: *Test, db: Sqlite_Db, rows: [] Agree, $filter: Code, $call := #caller_code) #expand {
    #insert,scope(call) #run agree_text(filter, filter, call);
}

// With the Jai for it, where that is written differently.
agree_as :: (t: *Test, db: Sqlite_Db, rows: [] Agree, $filter: Code, $jai: Code, $call := #caller_code) #expand {
    #insert,scope(call) #run agree_text(filter, jai, call);
}

// The first row of an order, and the last, by what is in them.
agree_order :: (t: *Test, db: Sqlite_Db, rows: [] Agree, $value: Code, $call := #caller_code) #expand {
    #insert,scope(call) #run order_text(value, call);
}

values_in_json_compare_as_in_jai :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    for x: AGREE_NUMBERS {
        agree(t, db, rows, #code it.js_n == x);
        agree(t, db, rows, #code it.js_n < x);
        agree(t, db, rows, #code it.v.n >= x);
        agree(t, db, rows, #code it.js_n != x && it.n != x);
        agree_as(t, db, rows, #code between(it.js_n, 5, x), #code it.js_n >= 5 && it.js_n <= x);
        agree_as(t, db, rows, #code in(it.js_n, s64.[7, x]), #code it.js_n == 7 || it.js_n == x);
    }
    for x: AGREE_TEXTS {
        agree(t, db, rows, #code it.js_text == x);
        agree(t, db, rows, #code it.v.text != x);
        agree_as(t, db, rows, #code length(it.js_text) > length(x), #code it.js_text.count > x.count);
        agree_as(t, db, rows, #code length(it.v.text) == length(x), #code it.v.text.count == x.count);
        agree_as(t, db, rows, #code coalesce(it.js_text, "?") == x, #code it.js_text == x);
        agree_as(t, db, rows, #code contains_text(it.js_text, x), #code !x || contains(to_lower_copy(it.js_text,, temp), to_lower_copy(x,, temp)));
        agree_as(t, db, rows, #code it.js_text == sql("%x"), #code it.js_text == x);
        agree_as(t, db, rows, #code sql("%x") != it.js_text, #code it.js_text != x);
    }
    agree(t, db, rows, #code it.js_on);
    agree(t, db, rows, #code it.js_on == it.on && it.v.on);
    agree(t, db, rows, #code it.js_small > 100);
    agree_as(t, db, rows, #code it.js_small + it.small > 10, #code cast(s64) it.js_small + it.small > 10);
    agree(t, db, rows, #code it.js_size == .LARGE || it.v.size == .SMALL);
    agree_as(t, db, rows, #code abs(it.js_n + 1) == 9, #code it.js_n == 8 || it.js_n == -10);
} @test

// A float32 is the same one in a column, in JSON and in the program.
float32_compares_as_in_jai :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    for x: AGREE_FLOATS {
        agree(t, db, rows, #code it.f == x);
        agree(t, db, rows, #code it.v.f == x);
        agree(t, db, rows, #code it.js_f == x);
        agree(t, db, rows, #code it.f < x);
        agree(t, db, rows, #code it.v.f < x);
        agree(t, db, rows, #code it.v.f <= x);
        agree(t, db, rows, #code it.v.f >= x);
        agree(t, db, rows, #code it.js_f > x);
        agree(t, db, rows, #code it.js_f != x);
        agree(t, db, rows, #code -it.v.f == x);
        agree(t, db, rows, #code -it.f == x);
        agree_as(t, db, rows, #code in(it.v.f, float32.[7, x]),                #code it.f == 7 || it.f == x);
        agree_as(t, db, rows, #code not_in(it.js_f, float32.[x]),              #code it.f != x);
        agree_as(t, db, rows, #code in(it.f, float32.[7, x]),                  #code it.f == 7 || it.f == x);
        agree_as(t, db, rows, #code between(it.v.f, x, 2),                     #code it.f >= x && it.f <= 2);
        agree_as(t, db, rows, #code between(x, it.v.f, it.v.g),                #code x >= it.f && x <= it.g);
        agree_as(t, db, rows, #code between(x, it.v.f, 2),                     #code x >= it.f && x <= 2);
        agree_as(t, db, rows, #code between(x, 0.1, it.v.f),                   #code x >= 0.1 && x <= it.f);
        agree_as(t, db, rows, #code between(x, it.f, 2),                       #code x >= it.f && x <= 2);
        agree_as(t, db, rows, #code abs(it.v.f) == x,                          #code magnitude(it.f) == x);
        agree_as(t, db, rows, #code abs(it.f) == x,                            #code magnitude(it.f) == x);
        agree_as(t, db, rows, #code coalesce(it.v.f, x) == x,                  #code it.f == x);
        agree_as(t, db, rows, #code coalesce(it.f, x) == x,                    #code it.f == x);
        agree_as(t, db, rows, #code coalesce(x, it.v.f) == x,                  #code true);
        agree_as(t, db, rows, #code coalesce(x, it.f) == it.f,                 #code it.f == x);
        agree_as(t, db, rows, #code is_same(it.v.f, some(x)),                  #code it.f == x);
        y: Agree_Ratio = xx x;
        agree(t, db, rows, #code it.ratio == y);
        wide := cast(float64) x;
        agree_as(t, db, rows, #code it.f == wide,                              #code cast(float64) it.f == wide);
        agree_as(t, db, rows, #code it.d == wide,                              #code it.d == wide);
        agree_as(t, db, rows, #code it.js_d == wide,                           #code it.d == wide);
    }
    // A number written in the filter is a float32 too.
    TENTH :: 0.1;
    agree(t, db, rows, #code it.f == 0.1);
    agree(t, db, rows, #code it.f <= 0.1);
    agree(t, db, rows, #code it.f == -0.1);
    agree(t, db, rows, #code it.v.f == 0.1);
    agree_as(t, db, rows, #code it.v.f == 0.10000000149011612, #code it.f == 0.1);
    agree(t, db, rows, #code it.f == 0.10000000149011612);
    agree(t, db, rows, #code it.f > 0.10000000149);
    agree(t, db, rows, #code it.f < 0.3333333333);
    agree(t, db, rows, #code it.v.f == -0.1);
    agree(t, db, rows, #code it.js_f > 0.1);
    agree(t, db, rows, #code it.js_f == 16777216);
    agree(t, db, rows, #code it.js_f == 4294967296);
    agree(t, db, rows, #code it.js_f == TENTH && it.f == TENTH);
    agree_as(t, db, rows, #code it.d == 0.1, #code it.d == 0.1);
    agree_as(t, db, rows, #code coalesce(it.f, 0.2) == 0.1, #code it.f == 0.1);
    agree_as(t, db, rows, #code coalesce(0.2, it.v.f) == 0.2, #code true);
    agree_as(t, db, rows, #code is_same(it.f, 0.1), #code it.f == 0.1);
    agree_as(t, db, rows, #code coalesce(it.f, it.d) == 0.1, #code cast(float64) it.f == cast(float64) 0.1);    // A float64, as one of them is.
    // A number between two columns is each one's own kind of float.
    tenth: float64 = 0.1;
    single: float32 = 0.1;
    agree_as(t, db, rows, #code between(0.1, it.f, it.d),   #code single >= it.f && tenth <= it.d);
    agree_as(t, db, rows, #code between(0.1, it.d, it.f),   #code tenth >= it.d && single <= it.f);
    agree_as(t, db, rows, #code between(0.1, it.v.f, it.g), #code single >= it.f && single <= it.g);
    agree_as(t, db, rows, #code between(0.1, it.f, it.v.g), #code single >= it.f && single <= it.g);
    agree_as(t, db, rows, #code between(0.1, it.f, tenth),  #code single >= it.f);
    agree_as(t, db, rows, #code between(5, it.n, it.js_n),  #code 5 >= it.n && 5 <= it.js_n);
    agree_as(t, db, rows, #code between(.LARGE, it.size, it.v.number), #code Agree_Size.LARGE >= it.size && Agree_Size.LARGE <= it.size);
    small: u16 = 3;
    agree_as(t, db, rows, #code it.v.f < small, #code it.f < 3);
    agree_as(t, db, rows, #code it.f < small,   #code it.f < 3);
    // With each other.
    agree(t, db, rows, #code it.v.f == it.js_f);
    agree(t, db, rows, #code it.v.f == it.v.g);
    agree(t, db, rows, #code it.f < it.g);
    agree(t, db, rows, #code it.v.f < it.v.g);
} @test

// Any float32 at all, the smallest and largest too, and its neighbours.
every_kind_of_float32 :: (t: *Test) {
    Floats :: struct @table(floats) { id: s64; @primary_key plain: float32; inside: struct { f: float32; }; @json }
    db := memory_db(); defer close(*db);
    create_table(db, Floats);
    seed: u64 = 88172645463325252;
    values: [..] float32;
    values.allocator = temp;
    while values.count < 600 {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17;
        bits := cast(u32) (seed & 0x7fff_ffff);
        if values.count % 3 == 0 bits &= 0x007f_ffff;                        // Below the normal ones.
        if bits >= 0x7f80_0000 - 2 continue;                                 // Infinity and NaN.
        for 0..1 { value := (cast(*float32) *bits).*; array_add(*values, value); bits += 1; }
    }
    rows := NewArray(values.count, Floats,, temp);
    for values rows[it_index] = .{it_index + 1, it, .{it}};
    expect_equal(insert_many(db, rows).kind, Sqlite_Error_Kind.NONE);
    for x: values {
        if it_index % 7 continue;
        same, less: int;
        for values { if it == x same += 1; if it < x less += 1; }
        { n, e := count(db, Floats, #code it.plain == x);    if !expect_equal(n, same, e.message) break; }
        { n, e := count(db, Floats, #code it.inside.f == x); if !expect_equal(n, same, tprint("%", x)) break; }
        { n, e := count(db, Floats, #code it.inside.f < x);  if !expect_equal(n, less, tprint("%", x)) break; }
        { n, e := count(db, Floats, #code in(it.inside.f, float32.[x])); if !expect_equal(n, same, tprint("%", x)) break; }
    }
} @test

// What update_where leaves in a float32 column is a float32: the one that Jai would have put there.
float32_columns_hold_float32 :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    stored_single :: (t: *Test, db: Sqlite_Db, expected: (Agree) -> float32, loc := #caller_location) {
        found, err := select(db, Agree, order_by = #code it.id);
        defer free_rows(found);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, loc = loc);
        for found {
            // Raw, since reading one rounds it.
            stored, e := query_value(db, float64, "select f from agrees where id = ?", it.id);
            expect_equal(e.kind, Sqlite_Error_Kind.NONE, loc = loc);
            if !expect_equal(stored, cast(float64) expected(it), tprint("row %", it.id), loc = loc) break;
        }
    }
    third: float64 = 1.0 / 3.0;
    half: float32 = 0.3;
    LESS :: #code it.g < 1.0e30;
    { n, e := update_where(db, Agree, #code it.f = 0.1, LESS);       expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return ifx r.g < 1.0e30 then cast(float32) 0.1 else r.f; }); }
    { n, e := update_all(db, Agree, #code it.f = 16777217);          expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return 16777216; }); }
    { n, e := update_all(db, Agree, #code it.f = third);             expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return cast(float32) (cast(float64) 1.0 / 3.0); }); }
    { n, e := update_all(db, Agree, #code it.f = it.d);              expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return cast(float32) r.d; }); }
    { n, e := update_all(db, Agree, #code it.f = it.g);              expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return r.g; }); }
    { n, e := update_where(db, Agree, #code it.f = it.g / 3, LESS);  expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return ifx r.g < 1.0e30 then cast(float32) (cast(float64) r.g / 3.0) else r.g; }); }
    { n, e := update_where(db, Agree, #code { it.f = 0.5; it.n = 1; }, LESS); expect(n > 0, e.message); }
    { n, e := update_where(db, Agree, #code it.f += half, LESS);     expect(n > 0, e.message); stored_single(t, db, (r: Agree) -> float32 { return ifx r.g < 1.0e30 then cast(float32) (0.5 + cast(float64) cast(float32) 0.3) else r.g; }); }
    { n, e := update_where(db, Agree, #code it.f *= 0.1, LESS);      expect(n > 0, e.message); }
    expect_equal(raw_int(db, "select count(distinct f) from agrees where g < 1e30"), 1);
    expected: float32 = (cast(float32) 0.5 + cast(float32) 0.3) * cast(float32) 0.1;
    { n, e := count(db, Agree, #code it.f == expected);              expect(n > 40, e.message); }
    zero := 0.0;
    infinity: float64 = 1 / zero;
    { n, e := update_where(db, Agree, #code it.f = infinity, #code it.id == 2); expect_equal(n, 1, e.message); }
    { n, e := update_where(db, Agree, #code it.f = it.f + 1, #code it.id == 2); expect_equal(n, 1, e.message); }
    { n, e := count(db, Agree, #code it.f == infinity);                         expect_equal(n, 1, e.message); }
    // In the `set` of an upsert too, where `excluded` is the row that was given.
    given: Agree;
    given.id = 1;
    given.g = 0.3;
    given.js_text = "given";
    given.js_n = 77;
    given.size = .SMALL;
    stored, err := upsert(db, given, #code it.id, set = #code { it.f = excluded(it.g) / 3; it.text = excluded(it.js_text); it.n = excluded(it.js_n); });
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    wanted := given.g / 3;
    { n, e := count(db, Agree, #code it.f == wanted && it.id == 1);  expect_equal(n, 1, e.message); }
    expect_equal(stored.text, "given");
    expect_equal(stored.n, 77);
} @test

orders_are_those_of_the_values :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    agree_order(t, db, rows, #code it.js_n);
    agree_order(t, db, rows, #code it.v.n);
    agree_order(t, db, rows, #code it.js_f);
    agree_order(t, db, rows, #code it.v.f);
    agree_order(t, db, rows, #code it.f);
    agree_order(t, db, rows, #code it.js_small);
    agree_order(t, db, rows, #code it.size);
    agree_order(t, db, rows, #code it.v.number);
    agree_order(t, db, rows, #code -it.small);
    texts, err := select_values(db, string, Agree, #code it.js_text, order_by = #code it.js_text); defer free_values(texts);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(texts.count, rows.count);
    for i: 1..texts.count - 1 expect(compare_strings(texts[i - 1], texts[i]) <= 0, texts[i]);
} @test

functions_of_json_columns_take_their_values :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    largest, least: s64;
    largest_text := "";
    sum, on: int;
    for rows {
        largest = max(largest, it.js_n);
        least = min(least, it.js_n);
        if compare_strings(it.js_text, largest_text) > 0 largest_text = it.js_text;
        sum += it.js_small;
        if it.js_on on += 1;
    }
    { v, e := select_value(db, s64, Agree, #code max(it.js_n));        expect_equal(v, largest, e.message); }
    { v, e := select_value(db, s64, Agree, #code min(it.js_n));        expect_equal(v, least, e.message); }
    { v, e := select_value(db, string, Agree, #code max(it.js_text));  defer free(v); expect_equal(v, largest_text, e.message); }
    { v, e := select_value(db, int, Agree, #code sum(it.js_small));    expect_equal(v, sum, e.message); }
    { v, e := select_value(db, int, Agree, #code sum(it.js_on));       expect_equal(v, on, e.message); }
    { v, e := select_value(db, float64, Agree, #code avg(it.js_on));   expect_equal(v, 0.5, e.message); }
    { v, e := select_value(db, float64, Agree, #code avg(it.size));    expect_equal(v, 2.0, e.message); }
    { v, e := select_value(db, float64, Agree, #code avg(it.v.number)); expect_equal(v, 2.0, e.message); }
    wide: float64 = 0.1;    // A sum is a float64, whatever it's of.
    { v, e := select_value(db, bool, Agree, #code sum(it.js_f) > wide && avg(it.v.f) > wide, #code it.f > 1); expect(v, e.message); }
    { v, e := select_value(db, float32, Agree, #code max(it.js_f));    expect_equal(v, 3.4e38, e.message); }
    { v, e := select_value(db, bool, Agree, #code it.js_on, #code it.id == 1);      expect_equal(v, true, e.message); }
    bytes := u8.[1, 0, 2];
    view: [] u8 = bytes;
    { n, e := count(db, Agree, #code length(it.js_text) == length(view)); texts := 0; for rows if it.js_text.count == 3 texts += 1; expect_equal(n, texts, e.message); }
    { v, e := select_value(db, string, Agree, #code it.js_size, #code it.id == 1);  defer free(v); expect_equal(v, "SMALL", e.message); }
    { v, e := select_value(db, string, Agree, #code it.v, #code it.id == 1);        defer free(v); expect(begins_with(v, "{\"f\":0.0,"), v); }    // Its JSON, as it's no single value.
    values, err := select_values(db, string, Agree, #code it.js_text, #code it.id <= 12, order_by = #code it.id); defer free_values(values);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    for values expect_equal(it, AGREE_TEXTS[it_index]);
} @test

Agree_Cents :: struct { value: s64;     SQL_TYPE :: "INTEGER"; sql_encode :: (c: Agree_Cents) -> s64 { return c.value; }     sql_decode :: (raw: s64) -> Agree_Cents { return .{raw}; } }
Agree_Grams :: struct { value: float64; SQL_TYPE :: "REAL";    sql_encode :: (g: Agree_Grams) -> float64 { return g.value; } sql_decode :: (raw: float64) -> Agree_Grams { return .{raw}; } }

// A custom type counts as what it's stored as, and stays what it is.
codecs_in_functions :: (t: *Test) {
    Parcel :: struct @table(parcels) { id: s64; @primary_key price: Agree_Cents; weight: Agree_Grams; }
    db := memory_db(); defer close(*db);
    create_table(db, Parcel);
    for 1..3 insert_id(db, Parcel.{price = .{it * 10}, weight = .{it + 0.5}});
    { v, e := select_value(db, Agree_Cents, Parcel, #code sum(it.price));   expect_equal(v.value, 60, e.message); }
    { v, e := select_value(db, Agree_Grams, Parcel, #code sum(it.weight));  expect_equal(v.value, 7.5, e.message); }
    { v, e := select_value(db, float64, Parcel, #code avg(it.price));       expect_equal(v, 20.0, e.message); }
    { v, e := select_value(db, Agree_Cents, Parcel, #code max(it.price));   expect_equal(v.value, 30, e.message); }
    x := Agree_Cents.{20};
    { n, e := count(db, Parcel, #code coalesce(it.price, x) > x);           expect_equal(n, 1, e.message); }
    { n, e := count(db, Parcel, #code abs(it.price) == x);                  expect_equal(n, 1, e.message); }
} @test

// 2^63 and more in an enum is a negative number in a column, and a name in JSON. Both are told from the others.
enums_with_the_top_bit :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    agree(t, db, rows, #code it.top == .TOP);
    agree(t, db, rows, #code it.top != .TOP);
    agree(t, db, rows, #code it.v.top == .TOP);
    agree(t, db, rows, #code it.v.top != .ALL);
    agree(t, db, rows, #code (it.bits & .TOP) != 0);
    agree(t, db, rows, #code (it.bits & .TOP) == .TOP);
    agree(t, db, rows, #code (it.bits & (Agree_Bits.TOP | Agree_Bits.A)) == .A);
    for x: Agree_Top.[.NONE, .TOP, .ALL] {
        agree(t, db, rows, #code it.top == x);
        agree(t, db, rows, #code it.v.top != x);
        agree_as(t, db, rows, #code in(it.top, Agree_Top.[x]), #code it.top == x);
    }
    top := Agree_Bits.TOP;
    raw: u64 = 0x8000_0000_0000_0000;
    agree(t, db, rows, #code (it.bits & top) == top);
    agree_as(t, db, rows, #code (it.bits & raw) == raw, #code (it.bits & .TOP) == .TOP);
    Counted :: struct @table(counted) { id: s64; @primary_key u: u64; @u64_bits v: u64; @u64_bits small: u64; @u64_bits }
    create_table(db, Counted);
    numbers := u64.[0, 1, 0x7fff_ffff_ffff_ffff, raw, raw + 1, 0xffff_ffff_ffff_ffff, 5];
    for numbers insert_id(db, Counted.{u = it, v = ifx it_index % 2 then it else 5, small = 3});
    for x: numbers {
        same, differ, both := 0;
        for numbers {
            if it == x same += 1; else differ += 1;
            if (it & x) == x both += 1;
        }
        { n, e := count(db, Counted, #code it.u == x);                     expect_equal(n, same, e.message); }
        { n, e := count(db, Counted, #code it.u != x);                     expect_equal(n, differ, e.message); }
        { n, e := count(db, Counted, #code (it.u & x) == x);               expect_equal(n, both, e.message); }
        { n, e := count(db, Counted, #code in(it.u, u64.[x]));             expect_equal(n, same, e.message); }
        { n, e := count(db, Counted, #code coalesce(it.u, x) == x);        expect_equal(n, same, e.message); }
        { n, e := count(db, Counted, #code is_same(it.u, some(x)));        expect_equal(n, same, e.message); }
    }
    // The order that the messages write out.
    ups := select_values(db, u64, Counted, #code it.u, order_by = #code .[sql("%(it.u) < 0"), sql("%(it.u)")]); defer free_values(ups);
    for i: 1..ups.count - 1 expect(ups[i - 1] < ups[i], tprint("% before %", ups[i - 1], ups[i]));
    downs := select(db, Counted, order_by = #code .[sql("%(it.u) < 0"), sql("%(it.u)")], descending = true); defer free_rows(downs);
    for i: 1..downs.count - 1 expect(downs[i - 1].u > downs[i].u, tprint("% after %", downs[i - 1].u, downs[i].u));
    Counts: Orm_Columns(Counted);
    q := every_row(Counted);
    q.order = "u < 0, u";
    rows_dynamic, e := select_dynamic(db, Counted, q); defer free_rows(rows_dynamic);
    for i: 1..rows_dynamic.count - 1 expect(rows_dynamic[i - 1].u < rows_dynamic[i].u);
    for Orm_Expr(Counted).[Counts.u > 5, Counts.u <= 5, sorted(every_row(Counted), Counts.u)] {
        n, problem := count_dynamic(db, Counted, it);
        expect(contains(problem.message, "is a u64 stored as its bits"), problem.message);
    }
    { n, e := count_dynamic(db, Counted, Counts.u == raw); expect_equal(n, 1, e.message); }
    // What is made from one is still one, with its bits, and can be null if it says so.
    agree_as(t, db, rows, #code coalesce(it.bits, .A) == .TOP,       #code it.bits == .TOP);
    agree_as(t, db, rows, #code coalesce(it.bits, top) == top,       #code it.bits == .TOP);
    agree_as(t, db, rows, #code coalesce(it.top, .ONE) == null,      #code false);
    agree_as(t, db, rows, #code coalesce(it.size, .LARGE) != null,   #code true);
    // One without a name is a number in JSON, which SQLite can't hold.
    unnamed := cast,no_check(Agree_Top) cast(u64) 0xf000_0000_0000_0000;
    { n, e := count(db, Agree, #code it.v.top != unnamed); expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    // Nor where none of the names is that large, so that the build can't tell.
    Plain  :: enum u64 { A; B; }
    Plains :: enum_flags u64 { A; B; }
    Loose  :: struct @table(loose) { id: s64; @primary_key v: struct { e: Plain; @json(as_number)
        f: Plains; }; @json }
    create_table(db, Loose);
    large := cast,no_check(Plain) cast(u64) 0x8000_0000_0000_0000;
    flags := cast,no_check(Plains) cast(u64) 0x8000_0000_0000_0001;
    row: Loose;
    row.v.e = large;
    insert_id(db, row);
    refused :: (t: *Test, n: int, e: Sqlite_Error, loc := #caller_location) {
        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH, loc = loc);
        expect(contains(e.message, "which can't be compared with what is in JSON"), e.message, loc = loc);
    }
    { n, e := delete_where(db, Loose, #code it.v.e != large);               refused(t, n, e); }
    { n, e := count(db, Loose, #code is_same(it.v.e, some(large)));         refused(t, n, e); }
    { n, e := count(db, Loose, #code it.v.f == flags);                      refused(t, n, e); }
    { n, e := count(db, Loose, #code not_in(it.v.e, Plain.[large]));        refused(t, n, e); }
    { n, e := count(db, Loose, #code in(it.v.f, Plains.[.A, flags]));       refused(t, n, e); }
    { n, e := count(db, Loose, #code it.v.e != .A && it.v.f == 0);          expect_equal(n, 1, e.message); }
} @test

// The same for filters built while running, which say so when they run.
dynamic_orders_that_would_be_wrong_are_errors :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Named :: struct @table(named) { id: s64; @primary_key size: Agree_Size; @as_text number: Agree_Size; top: Agree_Top; n: s64; @json }
    create_table(db, Named);
    insert_id(db, Named.{size = .SMALL, number = .SMALL, top = .TOP, n = 9});
    insert_id(db, Named.{size = .LARGE, number = .LARGE, top = .NONE, n = 10});
    Cols: Orm_Columns(Named);
    refused :: (t: *Test, db: Sqlite_Db, q: Orm_Expr($T), part: string, loc := #caller_location) {
        rows, err := select_dynamic(db, T, q); defer free_rows(rows);
        expect_equal(err.kind, Sqlite_Error_Kind.MISUSE, loc = loc);
        expect(contains(err.message, part), err.message, loc = loc);
    }
    refused(t, db, sorted(every_row(Named), Cols.n), "has another order than its value");
    refused(t, db, sorted(every_row(Named), Cols.size), "by the alphabet");
    refused(t, db, sorted(every_row(Named), Cols.top), "2^63 or more");
    refused(t, db, Cols.size > .LARGE, "by the alphabet");
    refused(t, db, Cols.size <= .LARGE, "by the alphabet");
    refused(t, db, Cols.top < .TOP, "2^63 or more");
    { n, e := count_dynamic(db, Named, Cols.size != .LARGE);  expect_equal(n, 1, e.message); }
    { n, e := count_dynamic(db, Named, Cols.number > .LARGE); expect_equal(n, 1, e.message); }
    { n, e := count_dynamic(db, Named, Cols.top == .TOP);     expect_equal(n, 1, e.message); }
    q := every_row(Named);
    q.order = "n ->> '$'";    // As the message says.
    rows, err := select_dynamic(db, Named, q); defer free_rows(rows);
    expect_equal(rows[0].n, 9, err.message);
} @test

// `~0` is -1 where an s64 is wanted, and 0xffff_ffff_ffff_ffff is the same bits without being that.
complements_are_signed :: (t: *Test) {
    rows := agree_rows();
    db := agree_db(rows); defer close(*db);
    agree(t, db, rows, #code it.n > ~0);
    agree(t, db, rows, #code it.v.n > ~0);
    agree(t, db, rows, #code it.js_n == ~9);
    { n, e := update_where(db, Agree, #code { it.js_n = ~5; it.n = ~5; }, #code it.id == 1); expect_equal(n, 1, e.message); }
    { n, e := count(db, Agree, #code it.js_n == -6 && it.n == -6); expect_equal(n, 1, e.message); }
    value, problem := make_json(~5,, temp);
    expect_equal(value.text, "-6", problem);
    value, problem = make_json(cast(u64) 0xffff_ffff_ffff_ffff,, temp);
    expect_equal(value.text, "18446744073709551615", problem);
    // A named constant below zero can't be told from one of 2^63 or more on the official compiler, so the ORM refuses it there. A variable is right on both.
    #if #exists(BUILD_OS) FIVE_BELOW :: -5; else FIVE_BELOW := -5;
    value, problem = make_json(FIVE_BELOW,, temp);
    expect_equal(value.text, "-5", problem);
    value, problem = make_json(-5,, temp);
    expect_equal(value.text, "-5", problem);
    object, _ := parse_json("{}",, temp);
    expect_equal(json_put(*object, "a", ~5), "");
    expect_equal(json_put(value = *object, path = "b", new = cast(u64) 0xffff_ffff_ffff_ffff), "");
    expect_equal(json_to_string(object), "{\"a\":-6,\"b\":18446744073709551615}");
} @test

// Keys that are constants. One of 2^63 or more without a type doesn't compile, as it would be a negative number by then.
keys_that_are_constants :: (t: *Test) {
    Keyed  :: struct @table(keyed)  { id: s64; @primary_key n: int; }
    Hashed :: struct @table(hashed) { id: u64; @primary_key @u64_bits n: int; }
    #if #exists(BUILD_OS) LAST :: -1; else LAST := -1;    // See FIVE_BELOW.
    TOP  :: 0x8000_0000_0000_0000;
    ALL  :: 0xffff_ffff_ffff_ffff;
    all: u64 = ALL;
    top: u64 = TOP;
    db := memory_db(); defer close(*db);
    create_table(db, Keyed);
    create_table(db, Hashed);
    exec(db, "insert into keyed values (-1, 10), (-2, 20), (5, 50)");
    exec(db, "insert into hashed values (-1, 10), (5, 50)");
    { row, found := find(db, Keyed, LAST);          expect(found && row.n == 10); }
    { row, found := find(db, Keyed, -2);            expect(found && row.n == 20); }
    { row, found := find(db, Keyed, 5);             expect(found && row.n == 50); }
    { row, found := find(db, Keyed, all);           expect(!found); }
    #if #exists(BUILD_OS) { { row, found := find(db, Keyed, cast(u64) ALL); expect(!found); } }
    // Its bits are the key. Without a type such a constant is refused on the official compiler, as one below zero is: see FIVE_BELOW.
    #if #exists(BUILD_OS) {
        { row, found := find(db, Hashed, ALL);      expect(found && row.n == 10); }
        { row, found := find(db, Hashed, TOP);      expect(!found); }
    }
    { row, found := find(db, Hashed, all);          expect(found && row.n == 10); }
    { row, found := find(db, Hashed, top);          expect(!found); }
    expect_equal(delete_by_id(db, Keyed, all).kind, Sqlite_Error_Kind.NONE);
    expect_equal(count(db, Keyed), 3);
    expect_equal(delete_by_id(db, Keyed, LAST).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(id) from (select id from keyed order by id)"), "-2,5");
    // A variable below zero is no u64, though one has its bits.
    n := -1;
    small: s32 = -1;
    { row, found := find(db, Hashed, n);            expect(!found); }
    { row, found := find(db, Hashed, small);        expect(!found); }
    { row, found := find(db, Hashed, key = n);      expect(!found); }
    { row, found := find(db, Hashed, 5);            expect(found && row.n == 50); }
    expect_equal(delete_by_id(db, Hashed, n).kind, Sqlite_Error_Kind.NONE);
    expect_equal(count(db, Hashed), 2);
    big: u64 = ALL;
    { row, found := find(db, Hashed, big);          expect(found && row.n == 10); }
    // But an Orm_Id of such a row has its bits.
    id := id_of(Hashed.{id = ALL});
    { row, found := find(db, id);                   expect(found && row.n == 10); }
    { row, found := find(db, Hashed, id);           expect(found && row.n == 10); }
    { c, e := count(db, Hashed, #code it.id == id); expect_equal(c, 1, e.message); }
    #if #exists(BUILD_OS) expect_equal(delete_by_id(db, Hashed, ALL).kind, Sqlite_Error_Kind.NONE);
    else                  expect_equal(delete_by_id(db, Hashed, all).kind, Sqlite_Error_Kind.NONE);
    expect_equal(count(db, Hashed), 1);
} @test

// The same in filters and in what is written.
numbers_below_zero_are_no_u64 :: (t: *Test) {
    Wide :: struct @table(wide) { id: s64; @primary_key u: u64; @u64_bits maybe: Orm_Nullable(u64); @u64_bits }
    ALL :: 0xffff_ffff_ffff_ffff;
    all: u64 = ALL;
    Signed :: #type,distinct s64;
    db := memory_db(); defer close(*db);
    create_table(db, Wide);
    exec(db, "insert into wide values (1, -1, -1), (2, 5, 5), (3, -2, null)");
    n := -1;
    tiny: s8 = -1;
    distinct_one: Signed = xx n;
    five := 5;
    { c, e := count(db, Wide, #code it.u == n);                      expect_equal(c, 0, e.message); }
    { c, e := count(db, Wide, #code it.u != n);                      expect_equal(c, 3, e.message); }
    { c, e := count(db, Wide, #code it.u == tiny);                   expect_equal(c, 0, e.message); }
    { c, e := count(db, Wide, #code it.u == distinct_one);           expect_equal(c, 0, e.message); }
    { c, e := count(db, Wide, #code it.u == five);                   expect_equal(c, 1, e.message); }
    #if #exists(BUILD_OS) { { c, e := count(db, Wide, #code it.u == ALL);  expect_equal(c, 1, e.message); } }
    #if #exists(BUILD_OS) { { c, e := count(db, Wide, #code it.u == cast(u64) ALL); expect_equal(c, 1, e.message); } }
    #if #exists(BUILD_OS) { { c, e := count(db, Wide, #code it.u == ~0);    expect_equal(c, 1, e.message); } }
    { c, e := count(db, Wide, #code it.u == all);                    expect_equal(c, 1, e.message); }
    { c, e := count(db, Wide, #code is_same(it.maybe, some(n)));     expect_equal(c, 0, e.message); }
    { c, e := count(db, Wide, #code is_same(it.maybe, some(five)));  expect_equal(c, 1, e.message); }
    { c, e := count(db, Wide, #code in(it.u, s64.[-1, 5]));          expect_equal(c, 1, e.message); }
    { c, e := count(db, Wide, #code not_in(it.u, s64.[-1, 5]));      expect_equal(c, 2, e.message); }
    { c, e := count(db, Wide, #code (it.u & n) == it.u);             expect_equal(c, 3, e.message); }    // All bits, as `&` wants them.
    // What may be given back or stored is an error.
    { c, e := count(db, Wide, #code coalesce(it.maybe, n) == all);   expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    { c, e := update_all(db, Wide, #code it.u = n);                  expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "a u64 is never below zero"), e.message); }
} @test

// Lists of every kind beside a value in JSON, which were once only tried with numbers.
lists_beside_values_in_json :: (t: *Test) {
    Listed :: struct @table(listed) { id: s64; @primary_key
        v: struct { name: string; mail: Email; owner: Orm_Id(Org); key: Orm_Id(Word, string); size: Agree_Size; number: Agree_Size; @json(as_number)
            n: s32; on: bool; f: float32; d: float64; flags: Perm; }; @json
        any: Orm_Json; @json
        text: string; @json }
    Word :: struct @table(words) { word: string; @primary_key }
    db := memory_db(); defer close(*db);
    create_table(db, Listed);
    row: Listed;
    row.v = .{name = "ann", mail = "a@x", owner = .{7}, key = .{"k"}, size = .LARGE, number = .LARGE, n = 5, on = true, f = 0.1, d = 0.1, flags = .WRITE};
    row.any = make_json("ann",, temp);
    row.text = "ann";
    insert_id(db, row);
    names  := string.["bob", "ann"];
    mails  := Email.["b@x", "a@x"];
    owners := Orm_Id(Org).[.{6}, .{7}];
    keys   := Orm_Id(Word, string).[.{"j"}, .{"k"}];
    none: [] string;
    one :: (t: *Test, n: int, e: Sqlite_Error, wanted := 1, loc := #caller_location) { expect_equal(n, wanted, e.message, loc = loc); }
    { n, e := count(db, Listed, #code in(it.v.name, names));                      one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.mail, mails));                      one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.owner, owners));                    one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.key, keys));                        one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.number, Agree_Size.[.LARGE]));      one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.n, s64.[5, 6]));                    one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.on, bool.[true]));                  one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.f, float32.[0.1]));                 one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.d, float64.[0.1]));                 one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.flags, Perm.[.WRITE]));             one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.any, names));                         one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.text, names));                        one(t, n, e); }
    { n, e := count(db, Listed, #code not_in(it.v.name, names));                  one(t, n, e, 0); }
    { n, e := count(db, Listed, #code not_in(it.v.owner, Orm_Id(Org).[.{6}]));    one(t, n, e); }
    { n, e := count(db, Listed, #code in(it.v.name, none));                       one(t, n, e, 0); }
} @test

// No update leaves a number that the member can't hold: such a row could never be read again.
updates_store_what_the_members_hold :: (t: *Test) {
    Held :: struct @table(held) { id: s64; @primary_key n: s64; byte: u8; short: s16; word: u32; maybe: Orm_Nullable(s8); perm: Perm; d: float64; f: float32; org: Orm_Id(Org); }
    db := memory_db(); defer close(*db);
    exec(db, "pragma foreign_keys = off");
    create_table(db, Held);
    START :: "insert into held values (1, 300, 250, 100, 5, 100, 1, 1.5, 0, 1), (2, 7, 3, 4, 5, null, 2, 2.0, 0, 2)";
    exec(db, START);
    refused :: (t: *Test, db: Sqlite_Db, n: int, e: Sqlite_Error, message: string, loc := #caller_location) {
        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH, e.message, loc = loc);
        expect(contains(e.message, message), e.message, loc = loc);
        expect_equal(n, 0, loc = loc);
        rows, e2 := select(db, Held, order_by = #code it.id); defer free_rows(rows);
        expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message, loc = loc);
        if expect_equal(rows.count, 2, loc = loc) expect(rows[0].n == 300 && rows[0].byte == 250 && rows[1].byte == 3 && rows[0].perm == .READ, loc = loc);
    }
    ten := 10;
    many := 300;
    { n, e := update_all(db, Held, #code it.byte += ten);             refused(t, db, n, e, "held.byte: the value 260 does not fit in a u8"); }
    { n, e := update_all(db, Held, #code it.byte += 10);              refused(t, db, n, e, "held.byte: the value 260"); }
    { n, e := update_all(db, Held, #code it.byte -= 4);               refused(t, db, n, e, "held.byte: the value -1 does not fit in a u8"); }
    { n, e := update_all(db, Held, #code it.byte *= 2);               refused(t, db, n, e, "held.byte: the value 500"); }
    { n, e := update_all(db, Held, #code it.byte = it.n);             refused(t, db, n, e, "held.byte: the value 300"); }
    { n, e := update_all(db, Held, #code it.byte = it.n - 50 + 6);    refused(t, db, n, e, "held.byte: the value 256"); }
    { n, e := update_all(db, Held, #code it.byte = coalesce(it.maybe, it.n) + 200); refused(t, db, n, e, "held.byte: the value 300"); }
    { n, e := update_all(db, Held, #code it.short = -it.n * 200);     refused(t, db, n, e, "held.short: the value -60000 does not fit in a s16"); }
    { n, e := update_all(db, Held, #code it.word -= it.n);            refused(t, db, n, e, "held.word: the value -295 does not fit in a u32"); }
    { n, e := update_all(db, Held, #code it.maybe += 100);            refused(t, db, n, e, "held.maybe: the value 200 does not fit in a s8"); }
    { n, e := update_all(db, Held, #code it.n = it.d);                refused(t, db, n, e, "held.n: the value 1.5 does not fit in a s64"); }
    { n, e := update_all(db, Held, #code it.n += 9223372036854775807); refused(t, db, n, e, "does not fit in a s64"); }
    { n, e := update_all(db, Held, #code it.perm = it.perm | many);   refused(t, db, n, e, "held.perm: the value 301 does not fit in a Perm"); }
    { n, e := update_all(db, Held, #code it.perm = many);             refused(t, db, n, e, "held.perm: the value 300 does not fit"); }
    { n, e := update_all(db, Held, #code it.byte = many);             refused(t, db, n, e, "held.byte: the value 300 does not fit"); }
    { n, e := update_where(db, Held, #code { it.short = 1; it.byte += ten; }, #code it.id == 1); refused(t, db, n, e, "held.byte: the value 260"); }
    given: Held;
    given.id = 1; given.n = 1000;
    { row, e := upsert(db, given, #code it.id, set = #code it.byte = excluded(it.n));   refused(t, db, 0, e, "held.byte: the value 1000"); }
    { row, e := upsert(db, given, #code it.id, set = #code it.byte += 10);              refused(t, db, 0, e, "held.byte: the value 260"); }

    { n, e := update_all(db, Held, #code { it.word = it.n; it.byte = 3; it.n = 300; });             expect_equal(n, 2, e.message); }
    { n, e := update_all(db, Held, #code it.byte = it.word);                                         expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "held.byte: the value 300"), e.message); }
    exec(db, "update held set maybe = -100 where id = 1");
    { n, e := update_where(db, Held, #code it.byte = coalesce(it.maybe, 0), #code it.id == 1);       expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "held.byte: the value -100"), e.message); }
    { n, e := update_where(db, Held, #code it.byte = it.maybe, #code it.id == 1);                    expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "held.byte: the value -100"), e.message); }
    exec(db, "delete from held");
    exec(db, START);

    // And what fits goes in, with NULL as NULL.
    { n, e := update_all(db, Held, #code { it.byte += 5; it.short = it.n * 100; it.maybe += 27; it.perm = it.perm | .ADMIN; it.n = it.byte; it.org = it.org; }); expect_equal(n, 2, e.message); }
    expect_equal(raw_text(db, "select group_concat(byte || ',' || short || ',' || coalesce(maybe, 'null') || ',' || perm || ',' || n, ' ') from (select * from held order by id)"), "255,30000,127,5,250 8,700,null,6,3");
    { n, e := update_where(db, Held, #code it.n = it.d, #code it.id == 2);      expect_equal(n, 1, e.message); }    // 2.0 is an integer.
    expect_equal(raw_text(db, "select typeof(n) || n from held where id = 2"), "integer2");
    // A float32 is infinity from where it is in Jai.
    large: float64 = 1.0e39;
    just:  float64 = 3.4028235e38;
    zero := 0.0;
    infinity: float64 = 1 / zero;
    { n, e := update_all(db, Held, #code it.d = large);                         expect_equal(n, 2, e.message); }
    { n, e := update_all(db, Held, #code it.f = -it.d);                         expect_equal(n, 2, e.message); }
    { n, e := count(db, Held, #code it.f == infinity * -1);                     expect_equal(n, 2, e.message); }
    { n, e := update_all(db, Held, #code it.d = just);                          expect_equal(n, 2, e.message); }
    { n, e := update_all(db, Held, #code it.f = it.d * 1);                      expect_equal(n, 2, e.message); }
    largest: float32 = cast(float32) just;
    { n, e := count(db, Held, #code it.f == largest);                           expect_equal(n, 2, e.message); }
} @test

// `.NAME` first: it's stored as what it stands beside is.
an_enum_value_first_in_coalesce :: (t: *Test) {
    Pair :: struct @table(pairs) { id: s64; @primary_key number: Agree_Size; name: Orm_Nullable(Agree_Size); @as_text other: Agree_Size; @as_text }
    db := memory_db(); defer close(*db);
    create_table(db, Pair);
    insert_id(db, Pair.{number = .LARGE, name = some(Agree_Size.LARGE), other = .LARGE});
    insert_id(db, Pair.{number = .SMALL, other = .SMALL});
    { n, e := count(db, Pair, #code coalesce(.LARGE, it.name) == it.other);       expect_equal(n, 1, e.message); }
    { n, e := count(db, Pair, #code coalesce(.LARGE, it.name) == .LARGE);         expect_equal(n, 2, e.message); }
    { n, e := count(db, Pair, #code coalesce(.LARGE, it.number) == it.number);    expect_equal(n, 1, e.message); }
    wanted := Agree_Size.LARGE;
    { n, e := count(db, Pair, #code coalesce(.LARGE, it.name) == wanted);         expect_equal(n, 2, e.message); }
    { n, e := update_all(db, Pair, #code it.other = coalesce(.LARGE, it.name));   expect_equal(n, 2, e.message); }
    expect_equal(raw_text(db, "select group_concat(distinct other) from pairs"), "LARGE");
} @test

// SQLite's own length and LIKE stop at a zero byte.
texts_with_a_zero_byte :: (t: *Test) {
    Zeros :: struct @table(zeros) { id: s64; @primary_key text: string; inside: struct { text: string; }; @json bytes: [] u8; }
    db := memory_db(); defer close(*db);
    create_table(db, Zeros);
    insert_id(db, Zeros.{text = "éa bc", inside = .{"x"}});
    { n, e := count(db, Zeros, #code length(it.text) == 5 && length(it.inside.text) == 1);  expect_equal(n, 1, e.message); }
    { n, e := count(db, Zeros, #code contains_text(it.text, "A B"));                        expect_equal(n, 1, e.message); }
    insert_id(db, Zeros.{text = "a\0bc", inside = .{"a\0bc"}, bytes = .[97, 0, 98]});
    { n, e := count(db, Zeros, #code contains_text(it.text, "BC"));                         expect_equal(n, 2, e.message); }
    { n, e := count(db, Zeros, #code contains_text(it.text, "\0b"));                       expect_equal(n, 1, e.message); }
    { n, e := count(db, Zeros, #code contains_text(it.inside.text, "bc"));                  expect_equal(n, 1, e.message); }
    { n, e := count(db, Zeros, #code it.text == "a\0bc");                                  expect_equal(n, 1, e.message); }
    { n, e := count(db, Zeros, #code length(it.bytes) == 3);                                expect_equal(n, 1, e.message); }
    { n, e := delete_where(db, Zeros, #code length(it.text) < 2);                           expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "length(it.text): a text with a zero byte"), e.message); }
    { n, e := count(db, Zeros, #code length(it.inside.text) < 2);                           expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    Any_Zero :: struct @table(any_zero) { id: s64; @primary_key data: Orm_Json; @json }
    create_table(db, Any_Zero);
    insert_id(db, Any_Zero.{data = parse_json("{\"t\":\"a\\u0000b\"}",, temp)});
    { n, e := count(db, Any_Zero, #code length(it.data.t) < 2);                             expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    expect_equal(count(db, Zeros), 2);
    Columns: Orm_Columns(Zeros);
    { n, e := count_dynamic(db, Zeros, contains_text(Columns.text, "bc"));                  expect_equal(n, 2, e.message); }
    for part: string.["%", "_", "\\"] { n, e := count(db, Zeros, #code contains_text(it.text, part)); expect_equal(n, 0, e.message); }
} @test

// A u64's bits go with other numbers that are never below zero, and with keys that are its bits.
bits_beside_what_is_never_below_zero :: (t: *Test) {
    Wide_Key  :: struct @table(wide_keys)  { id: u64; @primary_key @u64_bits name: string; }
    Wide_Link :: struct @table(wide_links) { id: s64; @primary_key key: Orm_Id(Wide_Key); u: u64; @u64_bits v: u64; @u64_bits small: u8; }
    ALL :: 0xffff_ffff_ffff_ffff;
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Wide_Key, Wide_Link]);
    parents := Wide_Key.[.{ALL, "all"}, .{0x8000_0000_0000_0000, "top"}, .{5, "five"}];
    for parents insert_id(db, it);
    for parents insert_id(db, Wide_Link.{key = id_of(it), u = it.id, v = ALL, small = cast,no_check(u8) it.id});
    insert_id(db, Wide_Link.{key = id_of(parents[0]), u = 7, v = 7, small = 7});
    { n, e := count(db, Wide_Link, #code it.u == it.v);         expect_equal(n, 2, e.message); }
    { n, e := count(db, Wide_Link, #code it.u == it.small);     expect_equal(n, 2, e.message); }
    { n, e := count(db, Wide_Link, #code it.u == it.key);       expect_equal(n, 3, e.message); }
    { n, e := update_all(db, Wide_Link, #code it.v = it.small); expect_equal(n, 4, e.message); }
    // Relations go by such keys too.
    children, e1 := load_many(db, parents, Wide_Link, order_by = #code it.id); defer free_loaded(*children);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE, e1.message);
    expect(children.groups[0].count == 2 && children.groups[1].count == 1 && children.groups[2].count == 1);
    expect_equal(children.groups[1][0].u, cast(u64) 0x8000_0000_0000_0000);
    links := select(db, Wide_Link, order_by = #code it.id); defer free_rows(links);
    above, e2 := load_one(db, links, Wide_Key); defer free_loaded(*above);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
    for string.["all", "top", "five", "all"] if expect(above.of[it_index] != null) expect_equal(above.of[it_index].name, it);
} @test

// A constant that goes through a dynamic filter. One of 2^63 or more doesn't compile.
constants_in_dynamic_filters :: (t: *Test) {
    Plain :: struct @table(plain) { id: s64; @primary_key n: s64; u: u64; @u64_bits }
    #if #exists(BUILD_OS) LAST :: -1; else LAST := -1;    // See FIVE_BELOW.
    ALL  :: 0xffff_ffff_ffff_ffff;
    db := memory_db(); defer close(*db);
    create_table(db, Plain);
    exec(db, "insert into plain values (1, -1, -1), (2, 5, 5)");
    Cols: Orm_Columns(Plain);
    n := -1;
    { c, e := count_dynamic(db, Plain, Cols.n == LAST);                         expect_equal(c, 1, e.message); }
    #if #exists(BUILD_OS) { { c, e := count_dynamic(db, Plain, Cols.n == -1);     expect_equal(c, 1, e.message); } }
    { c, e := count_dynamic(db, Plain, Cols.n == n);                            expect_equal(c, 1, e.message); }
    { c, e := count_dynamic(db, Plain, 5 == Cols.n);                            expect_equal(c, 1, e.message); }
    { c, e := count_dynamic(db, Plain, Cols.n > LAST);                          expect_equal(c, 1, e.message); }
    #if #exists(BUILD_OS) { { c, e := count_dynamic(db, Plain, Cols.u == ALL);    expect_equal(c, 1, e.message); } }
    // Each condition on a line of its own: written into the call, its `n` was undeclared on the official compiler (trial report, round 15, 2026-12-12, linux-x64).
    { q := sql_condition(Plain, "n = ?", LAST);          c, e := count_dynamic(db, Plain, q); expect_equal(c, 1, e.message); }
    { q := sql_condition(Plain, "n = ? or n = ?", n, 5); c, e := count_dynamic(db, Plain, q); expect_equal(c, 2, e.message); }
    all: u64 = ALL;
    { c, e := count_dynamic(db, Plain, Cols.u == all);                          expect_equal(c, 1, e.message); }
    { q := sql_condition(Plain, "u = ?", all);           c, e := count_dynamic(db, Plain, q); expect_equal(c, 1, e.message); }
    #if #exists(BUILD_OS) { { c, e := count_dynamic(db, Plain, sql_condition(Plain, "u = ?", cast(u64) ALL)); expect_equal(c, 1, e.message); } }
    rows := select_dynamic(db, Plain, limited(sorted(every_row(Plain), Cols.n), 1, offset = 1)); defer free_rows(rows);
    expect(rows.count == 1 && rows[0].n == 5);
    page := select(db, Plain, order_by = #code it.n, limit = 1, offset = 1); defer free_rows(page);
    expect(page.count == 1 && page[0].n == 5);
} @test

// An Orm_Json may hold anything, and no update leaves a row of it that can't be read.
updates_from_any_json :: (t: *Test) {
    Hue :: enum u8 { RED; GREEN :: 5; }
    Loose :: struct @table(loose) @not_strict { id: s64; @primary_key small: u8; n: s64; hue: Hue; named: Hue; @as_text on: bool; d: float64; text: string; maybe: Orm_Nullable(u8); perm: Perm; at: Apollo_Time; x: Orm_Json; @json }
    db := memory_db(); defer close(*db);
    create_table(db, Loose);
    START: Loose; START.small = 1; START.on = true; START.text = "t"; START.perm = .READ;
    with :: (db: Sqlite_Db, row: Loose, json: string) {
        exec(db, "delete from loose");
        given := row;
        given.x = parse_json(json,, temp);
        insert_id(db, given);
    }
    readable :: (t: *Test, db: Sqlite_Db, loc := #caller_location) {
        rows, e := select(db, Loose); defer free_rows(rows);
        expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message, loc = loc);
        expect_equal(rows.count, 1, loc = loc);
    }
    refused :: (t: *Test, db: Sqlite_Db, n: int, e: Sqlite_Error, message: string, loc := #caller_location) {
        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH, e.message, loc = loc);
        expect(contains(e.message, message), e.message, loc = loc);
        expect_equal(n, 0, loc = loc);
        readable(t, db, loc);
    }
    for bad: string.["300", "-1", "1.5", "\"a\"", "\"5\"", "[1]", "{}", "1e300"] {
        with(db, START, tprint("{\"v\":%}", bad));
        { n, e := update_all(db, Loose, #code it.small = it.x.v);                         refused(t, db, n, e, "loose.small: the value "); }
        { n, e := update_all(db, Loose, #code it.maybe = it.x.v);                         refused(t, db, n, e, "loose.maybe: the value "); }
        { n, e := update_all(db, Loose, #code it.small = min(it.x.v));                    expect(e.kind != .NONE); readable(t, db); }
        { n, e := update_all(db, Loose, #code it.small = coalesce(it.x.v, 5));            refused(t, db, n, e, "loose.small: the value "); }
        { n, e := update_all(db, Loose, #code it.perm = it.x.v);                          refused(t, db, n, e, "loose.perm: the value "); }
        { n, e := update_all(db, Loose, #code it.on = it.x.v);                            refused(t, db, n, e, "loose.on: the value "); }
        { n, e := update_all(db, Loose, #code it.hue = it.x.v);                           refused(t, db, n, e, "loose.hue: the value "); }
        { n, e := update_all(db, Loose, #code it.hue = coalesce(it.x.v, it.hue));         refused(t, db, n, e, "loose.hue: the value "); }
        { n, e := update_all(db, Loose, #code it.hue = coalesce(it.hue, it.x.v));         expect_equal(n, 1, e.message); readable(t, db); }
        { n, e := update_all(db, Loose, #code it.named = it.x.v);                         refused(t, db, n, e, "loose.named: the value "); }
        { n, e := update_all(db, Loose, #code it.text = it.x.v);                          expect_equal(n, 1, e.message); readable(t, db); }
        with(db, START, bad);
        { n, e := update_all(db, Loose, #code it.small = it.x);                           refused(t, db, n, e, "loose.small: the value "); }
        given := START; given.id = select_value(db, s64, Loose, #code it.id);
        given.x = parse_json(bad,, temp);
        { row, e := upsert(db, given, #code it.id, set = #code it.small = it.x);          refused(t, db, 0, e, "loose.small: the value "); }
    }
    for bad: string.["\"a\"", "[1]", "1.5", "1e300"] {
        with(db, START, tprint("{\"v\":%}", bad));
        { n, e := update_all(db, Loose, #code it.n = it.x.v);                             refused(t, db, n, e, "loose.n: the value "); }
        { n, e := update_all(db, Loose, #code it.at = it.x.v);                            refused(t, db, n, e, "loose.at: the value "); }
        if bad[0] == #char "1" continue;
        { n, e := update_all(db, Loose, #code it.d = it.x.v);                             refused(t, db, n, e, "loose.d: the value "); }
    }
    with(db, START, "{\"v\":1}");
    { n, e := update_all(db, Loose, #code it.small = it.x.none);                          expect(e.kind != .NONE); readable(t, db); }    // NULL

    // What fits goes in.
    with(db, START, "{\"v\":255,\"hue\":5,\"name\":\"GREEN\",\"on\":false,\"d\":2,\"text\":\"it's\",\"p\":3}");
    { n, e := update_all(db, Loose, #code { it.small = it.x.v; it.n = it.x.v; it.hue = it.x.hue; it.named = it.x.name; it.on = it.x.on; it.d = it.x.d; it.text = it.x.text; it.maybe = it.x.none; it.perm = it.x.p; it.at = it.x.v; }); expect_equal(n, 1, e.message); }
    rows := select(db, Loose); defer free_rows(rows);
    if expect_equal(rows.count, 1) {
        r := rows[0];
        expect(r.small == 255 && r.n == 255 && r.hue == .GREEN && r.named == .GREEN && !r.on && r.d == 2 && r.text == "it's" && !r.maybe.has_value && r.perm == cast(Perm) 3);
    }

    // An enum without a name is stored in JSON as its number.
    Nameless :: struct @table(nameless) { id: s64; @primary_key named: Hue; @as_text number: Hue; v: struct { hue: Hue; n: Hue; @json(as_number)
    }; @json }
    create_table(db, Nameless);
    insert_id(db, Nameless.{v = .{xx 77, xx 77}});
    // Nor is one in a column of numbers.
    nameless := cast,no_check(Hue) 77;
    maybe: Orm_Nullable(Hue); maybe.has_value = true; maybe.value = nameless;
    { _, e := insert_id(db, Nameless.{number = nameless});                                expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "77 is not a value of"), e.message); }
    { n, e := update_all(db, Nameless, #code it.number = nameless);                       expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "nameless.number: 77 is not a value of"), e.message); }
    { n, e := update_all(db, Nameless, #code it.number = maybe);                          expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    { n, e := count(db, Nameless, #code it.number != nameless);                           expect_equal(n, 1, e.message); }
    { n, e := update_all(db, Nameless, #code it.named = it.v.hue);                        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "nameless.named: the value 77"), e.message); }
    { n, e := update_all(db, Nameless, #code it.number = it.v.n);                         expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "nameless.number: the value 77"), e.message); }
    exec(db, "update nameless set v = '{\"hue\":\"GREEN\",\"n\":5}'");
    { n, e := update_all(db, Nameless, #code { it.named = it.v.hue; it.number = it.v.n; });  expect_equal(n, 1, e.message); }
    { n, e := count(db, Nameless, #code it.named == .GREEN && it.number == .GREEN);          expect_equal(n, 1, e.message); }

    // A part of an Orm_Json is still JSON, in an Orm_Json.
    for part: string.["\"a\"", "\"5\"", "5", "true", "[1,\"b\"]", "{\"a\":1}"] {
        with(db, START, tprint("{\"v\":%}", part));
        { n, e := update_all(db, Loose, #code it.x = it.x.v);                             expect_equal(n, 1, e.message); }
        readable(t, db);
        expect_equal(raw_text(db, "select x from loose"), part);
    }
} @test

// In a UTF-16 database every ASCII letter has a zero byte.
texts_in_a_utf16_database :: (t: *Test) {
    Wide :: struct @table(wide) { id: s64; @primary_key text: string; inside: struct { text: string; }; @json }
    for encoding: string.["UTF-8", "UTF-16le", "UTF-16be"] {
        db := memory_db(); defer close(*db);
        exec(db, tprint("pragma encoding = '%'", encoding));
        create_table(db, Wide);
        insert_id(db, Wide.{text = "é bc", inside = .{"x"}});
        insert_id(db, Wide.{text = "", inside = .{"😀"}});
        expect_equal(raw_text(db, "pragma encoding"), encoding);
        { n, e := count(db, Wide, #code length(it.text) == 4 && length(it.inside.text) == 1); expect_equal(n, 1, e.message); }
        { n, e := count(db, Wide, #code length(it.text) == 0 && length(it.inside.text) == 1); expect_equal(n, 1, e.message); }
        { n, e := count(db, Wide, #code contains_text(it.text, "BC"));                        expect_equal(n, 1, e.message); }
        { n, e := update_all(db, Wide, #code it.id = length(it.text) + 300);                   expect_equal(n, 2, e.message); }
        for zero: string.["a\0bc", "\0", "ab\0"] {
            id := insert_id(db, Wide.{text = zero});
            { n, e := count(db, Wide, #code length(it.text) < 2);                             expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); expect(contains(e.message, "a text with a zero byte"), e.message); }
            delete_by_id(db, Wide, id);
        }
    }
} @test

// A @u64_bits column, alone and with a mask, by `==`, `!=` and `in`. What more there was went, as each of it was wrong for some number.
masks_of_a_u64 :: (t: *Test) {
    Masked :: struct @table(masked) { id: s64; @primary_key u: u64; @u64_bits v: u64; @u64_bits small: u8; }
    db := memory_db(); defer close(*db);
    create_table(db, Masked);
    TOP : u64 : 0xffff_ffff_ffff_fffe;
    insert_id(db, Masked.{u = 2,   v = 2, small = 2});
    insert_id(db, Masked.{u = TOP, v = 6, small = 6});
    mask := 4; high: u64 = 0x8000_0000_0000_0000; big := TOP;
    { n, e := count(db, Masked, #code (it.u & 4) != 0);                 expect_equal(n, 1, e.message); }
    { n, e := count(db, Masked, #code (it.u & mask) == 0);              expect_equal(n, 1, e.message); }
    { n, e := count(db, Masked, #code (it.u & high) == high);           expect_equal(n, 1, e.message); }
    { n, e := count(db, Masked, #code (it.u & high) != 0);              expect_equal(n, 1, e.message); }
    { n, e := count(db, Masked, #code (it.u & 3 & 2) == 2);             expect_equal(n, 2, e.message); }
    { n, e := count(db, Masked, #code (it.u & it.small) == it.small);   expect_equal(n, 2, e.message); }
    { n, e := count(db, Masked, #code (it.u & it.v) == it.v);           expect_equal(n, 2, e.message); }
    { n, e := count(db, Masked, #code in(it.u, u64.[2, TOP]));          expect_equal(n, 2, e.message); }
    { n, e := count(db, Masked, #code it.u == big);                     expect_equal(n, 1, e.message); }
    { n, e := update_all(db, Masked, #code { it.v = it.u; it.u = big; }); expect_equal(n, 2, e.message); }
    expect_equal(raw_text(db, "select group_concat(v || ',' || u, ' ') from (select * from masked order by id)"), "2,-2 -2,-2");
} @test

// An Orm_Id has the bits of its row's key. In an order or a sum it was a negative number, and `delete_where(it.key < 5)` took the row with 2^64-1.
ids_of_a_u64_key_are_its_bits :: (t: *Test) {
    Wide_Row :: struct @table(wide_rows) { id: u64; @primary_key @u64_bits name: string; }
    Pointing :: struct @table(pointing)  { id: s64; @primary_key key: Orm_Id(Wide_Row); maybe: Orm_Nullable(Orm_Id(Wide_Row)); n: s64; v: struct { key: Orm_Id(Wide_Row); }; @json }
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Wide_Row, Pointing]);
    ALL : u64 : 0xffff_ffff_ffff_ffff;
    five := insert_id(db, Wide_Row.{id = 5, name = "five"});
    last := insert_id(db, Wide_Row.{id = ALL, name = "last"});
    insert_id(db, Pointing.{key = five, v = .{five}});
    insert_id(db, Pointing.{key = last, maybe = some(five), v = .{last}});
    wide: u64 = ALL;
    minus := -1;
    { n, e := count(db, Pointing, #code it.key == last);                       expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.key != last);                       expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.key == wide);                       expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.key == 5);                          expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.key == minus);                      expect_equal(n, 0, e.message); }
    { n, e := count(db, Pointing, #code it.key.value == minus);                expect_equal(n, 0, e.message); }
    { n, e := count(db, Pointing, #code in(it.key, type_of(five).[five, last])); expect_equal(n, 2, e.message); }
    { n, e := count(db, Pointing, #code in(it.key, u64.[5, ALL]));             expect_equal(n, 2, e.message); }
    { n, e := count(db, Pointing, #code it.v.key == last);                     expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.v.key.value == 5);                  expect_equal(n, 1, e.message); }
    { n, e := count(db, Pointing, #code it.v.key.value == minus);              expect_equal(n, 0, e.message); }
    { n, e := count(db, Pointing, #code it.maybe != null);                     expect_equal(n, 1, e.message); }
    { n, e := update_all(db, Pointing, #code { it.maybe = it.key; it.key = last; }); expect_equal(n, 2, e.message); }
    expect_equal(raw_text(db, "select group_concat(maybe || ',' || key, ' ') from (select * from pointing order by id)"), "5,-1 -1,-1");
    Cols: Orm_Columns(Pointing);
    { n, e := count_dynamic(db, Pointing, Cols.key == last);                   expect_equal(n, 2, e.message); }
    { n, e := count_dynamic(db, Pointing, Cols.key < last);                    expect_equal(e.kind, Sqlite_Error_Kind.MISUSE); }
    { rows, e := select_dynamic(db, Pointing, sorted(every_row(Pointing), Cols.key)); expect_equal(e.kind, Sqlite_Error_Kind.MISUSE); }
} @test

// SQLite takes a NaN for NULL, which no `!=` is true of.
a_nan_in_a_filter_is_an_error :: (t: *Test) {
    Measured :: struct @table(measured) { id: s64; @primary_key d: float64; f: float32; n: s64; maybe: Orm_Nullable(float64); v: struct { d: float64; f: float32; }; @json }
    db := memory_db(); defer close(*db);
    create_table(db, Measured);
    insert_id(db, Measured.{d = 1, f = 1});
    zero: float64; zero32: float32;
    nan := zero / zero; nan32 := zero32 / zero32;
    given: Orm_Nullable(float64); given.has_value = true; given.value = nan;
    is_error :: (t: *Test, n: int, e: Sqlite_Error, loc := #caller_location) {
        expect_equal(n, 0, loc = loc);
        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH, loc = loc);
        expect(contains(e.message, "NaN"), e.message, loc = loc);
    }
    { n, e := count(db, Measured, #code it.d != nan);                        is_error(t, n, e); }
    { n, e := count(db, Measured, #code !(it.d < nan));                      is_error(t, n, e); }
    { n, e := count(db, Measured, #code it.f != nan32);                      is_error(t, n, e); }
    { n, e := count(db, Measured, #code it.v.d != nan);                      is_error(t, n, e); }
    { n, e := count(db, Measured, #code it.v.f != nan32);                    is_error(t, n, e); }
    { n, e := count(db, Measured, #code it.d + nan != 1);                    is_error(t, n, e); }
    { n, e := count(db, Measured, #code is_same(it.maybe, given));           is_error(t, n, e); }
    { n, e := count(db, Measured, #code not_in(it.d, float64.[1, nan]));     is_error(t, n, e); }
    { n, e := count(db, Measured, #code not_in(it.f, float32.[nan32]));      is_error(t, n, e); }
    { n, e := delete_where(db, Measured, #code it.d != nan);                 is_error(t, n, e); }
    Loose_Number :: struct @table(loose_numbers) { id: s64; @primary_key x: Orm_Json; @json }
    create_table(db, Loose_Number);
    insert_id(db, Loose_Number.{x = parse_json("1.5",, temp)});
    { n, e := count(db, Loose_Number, #code it.x != nan);                    is_error(t, n, e); }
    { n, e := count(db, Loose_Number, #code is_same(it.x.a, given));          is_error(t, n, e); }
    { n, e := count(db, Loose_Number, #code it.x == 1.5);                    expect_equal(n, 1, e.message); }
    Cols: Orm_Columns(Measured);
    { n, e := count_dynamic(db, Measured, Cols.d != nan);                    expect_equal(n, 0); expect(contains(e.message, "NaN"), e.message); }
    { n, e := count_dynamic(db, Measured, Cols.f < nan32);                   expect_equal(n, 0); expect(contains(e.message, "NaN"), e.message); }
    // An assignment is as an insert: NULL.
    { n, e := update_all(db, Measured, #code it.maybe = nan);                expect_equal(n, 1, e.message); }
    { n, e := count(db, Measured, #code it.maybe == null);                   expect_equal(n, 1, e.message); }
    { n, e := count(db, Measured, #code it.d == 1);                          expect_equal(n, 1, e.message); }
} @test
