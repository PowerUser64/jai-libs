// Stage 2: every kind of member round-trips, including the odd cases, and what is stored is what you'd expect from raw SQL.


Widths :: struct {
    id: s64; @primary_key
    a: s8;  b: s16; c: s32; d: s64;
    e: u8;  f: u16; g: u32;
    h: bool;
    i: float32; j: float64;
}

Bits :: struct { id: s64; @primary_key v: u64; @u64_bits }

Blobs :: struct {
    id: s64; @primary_key
    data: [] u8;
    fixed: [4] u8;
    text: string;
    maybe: Orm_Nullable([] u8);
    maybe_text: Orm_Nullable(string);
}

Enums :: struct {
    id: s64; @primary_key
    state: Status;
    named: Status; @as_text
    flags: Perm;
    maybe: Orm_Nullable(Status);
    maybe_named: Orm_Nullable(Color); @as_text
}

Dates :: struct {
    id: s64; @primary_key
    seen: Unix_Seconds;
    at: Apollo_Time;
    mail: Email;
    maybe_at: Orm_Nullable(Apollo_Time);
}

Place :: struct { city: string; zip: Orm_Nullable(int); }
Stamp :: struct { created: s64; changed: s64 = 5; }

Nested :: struct {
    using stamp: Stamp;
    id: s64; @primary_key
    home: Place; @flatten
    work: Place; @flatten
}

Vec3 :: struct {
    id: s64; @primary_key
    v: [3] float32; @as_blob
}

Refs :: struct {
    id: s64; @primary_key
    org: Orm_Id(Org);
    maybe: Orm_Nullable(Orm_Id(Org));
}

integers_of_every_width_round_trip :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Widths);
    v := Widths.{a = -128, b = -32768, c = -2147483648, d = -9223372036854775807 - 1, e = 255, f = 65535, g = 4294967295, h = true, i = 1.5, j = 0.1};
    stored, err := insert(db, v);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.a, -128);
    expect_equal(stored.b, -32768);
    expect_equal(stored.c, -2147483648);
    expect_equal(stored.d, -9223372036854775807 - 1);
    expect_equal(stored.e, 255);
    expect_equal(stored.f, 65535);
    expect_equal(stored.g, 4294967295);
    expect(stored.h);
    expect_equal(stored.i, 1.5);
    wanted_j: float64 = 0.1;
    expect(stored.j == wanted_j);
    expect_equal(raw_int(db, "select d = -9223372036854775808 from Widths"), 1);
    expect_equal(raw_int(db, "select g from Widths"), 4294967295);
    expect_equal(raw_int(db, "select h from Widths"), 1);
    expect_equal(raw_text(db, "select typeof(j) from Widths"), "real");
    expect_equal(raw_int(db, "select j = 0.1 from Widths"), 1);

    max := Widths.{id = 2, d = 9223372036854775807};
    back := insert(db, max);
    expect_equal(back.d, 9223372036854775807);
} @test

an_integer_too_big_for_the_member_is_an_error :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Widths);
    exec(db, "insert into Widths(id, a, b, c, d, e, f, g, h, i, j) values (1, 300, 0, 0, 0, 0, 0, 0, 0, 0, 0)");
    _, found, err := find(db, Widths, 1);
    expect(!found);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "Widths.a: the value 300 does not fit in a s8");
} @test

u64_is_the_bit_pattern :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Bits);
    stored, err := insert(db, Bits.{v = 18446744073709551615});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(stored.v == 18446744073709551615);
    expect_equal(raw_int(db, "select v from Bits"), -1);    // Which is why it takes a note.
} @test

nan_into_not_null_is_a_constraint_error :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Widths);
    zero: float64 = 0.0;
    nan := zero / zero;
    _, err := insert(db, Widths.{j = nan});
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_NOTNULL);
    infinity := 1.0 / zero;
    stored, err2 := insert(db, Widths.{id = 5, j = infinity});
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.j, infinity);
} @test

strings_and_blobs_round_trip_exactly :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Blobs);
    bytes := u8.[0, 1, 0, 255];
    with_nul := "a\0b";
    v: Blobs;
    v.data = bytes;
    v.fixed = u8.[1, 2, 3, 4];
    v.text = with_nul;
    v.maybe = some(cast([] u8) bytes);
    v.maybe_text = some("");
    stored, err := insert(db, v); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.data.count, 4);
    expect_equal(stored.data[3], 255);
    expect_equal(stored.fixed[2], 3);
    expect_equal(stored.text.count, 3);
    expect_equal(stored.text, with_nul);
    expect(stored.maybe.has_value);
    expect(stored.maybe_text.has_value);    // Empty, and not NULL.
    expect_equal(stored.maybe_text.value, "");
    expect_equal(raw_text(db, "select hex(data) from Blobs"), "000100FF");
    expect_equal(raw_text(db, "select hex(fixed) from Blobs"), "01020304");
    expect_equal(raw_int(db, "select length(cast(text as blob)) from Blobs"), 3);
    expect_equal(raw_text(db, "select typeof(maybe_text) from Blobs"), "text");
} @test

empty_blob_is_a_blob_and_not_null :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Blobs);
    v: Blobs;
    stored, err := insert(db, v); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select typeof(data) from Blobs"), "blob");
    expect_equal(raw_int(db, "select length(data) from Blobs"), 0);
    expect_equal(raw_text(db, "select typeof(maybe) from Blobs"), "null");
    expect_equal(stored.data.count, 0);
    expect(!stored.maybe.has_value);
    expect(!stored.maybe_text.has_value);
} @test

a_fixed_blob_of_the_wrong_length_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Blobs);
    // The table has a CHECK, so go around it to prove the reader checks too.
    exec(db, "PRAGMA ignore_check_constraints = ON");
    exec(db, "insert into Blobs(id, data, fixed, text) values (1, x'', x'0102', '')");
    _, found, err := find(db, Blobs, 1);
    expect(!found);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "Blobs.fixed: the blob has 2 bytes, but the member holds 4");
    exec(db, "delete from Blobs; PRAGMA ignore_check_constraints = OFF");
    err2 := exec(db, "insert into Blobs(id, data, fixed, text) values (1, x'', x'0102', '')");
    expect_equal(err2.code, cast(s32) C.CONSTRAINT_CHECK);
} @test

enums_store_numbers_or_names :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Enums);
    v := Enums.{state = .BANNED, named = .BANNED, flags = .READ | .ADMIN, maybe = some(Status.ACTIVE), maybe_named = some(Color.GREEN)};
    stored, err := insert(db, v);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.state, Status.BANNED);
    expect_equal(stored.named, Status.BANNED);
    expect_equal(stored.flags, Perm.READ | .ADMIN);
    expect(stored.maybe.has_value);
    expect_equal(stored.maybe_named.value, Color.GREEN);
    expect_equal(raw_int(db, "select state from Enums"), 5);
    expect_equal(raw_text(db, "select named from Enums"), "BANNED");
    expect_equal(raw_int(db, "select flags from Enums"), 5);
    expect_equal(raw_text(db, "select maybe_named from Enums"), "GREEN");
} @test

enum_values_that_do_not_exist_are_errors :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Enums);
    exec(db, "insert into Enums(id, state, named, flags) values (1, 9, 'ACTIVE', 0)");
    _, _, err := find(db, Enums, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "Enums.state: 9 is not a value of Status");

    exec(db, "update Enums set state = 0, named = 'GONE'");
    _, _, err2 := find(db, Enums, 1);
    expect_equal(err2.message, "Enums.named: \"GONE\" is not a value of Status");

    // Flags can hold any combination, so they aren't checked.
    exec(db, "update Enums set named = 'ACTIVE', flags = 200");
    row, found, err3 := find(db, Enums, 1);
    expect(found);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE);
    expect_equal(cast(int) row.flags, 200);
} @test

distinct_types_and_dates_round_trip :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Dates);
    at := APOLLO_TIME_FOR_JAN_1_1970 + milliseconds_to_apollo(1700000000123);
    stored, err := insert(db, Dates.{seen = 1700000000, at = at, mail = "a@x", maybe_at = some(at)});
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(cast(s64) stored.seen, 1700000000);
    expect(stored.at == at);
    expect_equal(cast(string) stored.mail, "a@x");
    expect(stored.maybe_at.has_value);
    // Dates are unix milliseconds, so SQL's date functions understand them, with known answers.
    expect_equal(raw_text(db, "select datetime(at / 1000, 'unixepoch') from Dates"), "2023-11-14 22:13:20");
    expect_equal(raw_text(db, "select datetime(seen, 'unixepoch') from Dates"), "2023-11-14 22:13:20");
    expect_equal(raw_int(db, "select at from Dates"), 1700000000123);
} @test

nested_structs_flatten_into_columns :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Nested);
    v := Nested.{created = 3, home = .{city = "Paris", zip = some(75)}, work = .{city = "Rome"}};
    stored, err := insert(db, v); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.created, 3);
    expect_equal(stored.changed, 5);
    expect_equal(stored.home.city, "Paris");
    expect_equal(stored.home.zip.value, 75);
    expect_equal(stored.work.city, "Rome");
    expect(!stored.work.zip.has_value);
    expect_equal(raw_text(db, "select home_city from Nested"), "Paris");
    expect_equal(raw_int(db, "select home_zip from Nested"), 75);
    expect_equal(raw_int(db, "select work_zip is null from Nested"), 1);
    expect_equal(raw_int(db, "select changed from Nested"), 5);

    rows, err2 := select(db, Nested, #code it.home.city == "Paris" && it.created == 3); defer free_rows(rows);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 1);
} @test

fixed_float_arrays_can_be_blobs :: (t: *Test) {
    // Leaves room for vector columns: a `[N] float32` with a note is a little-endian blob with a length check.
    db := memory_db(); defer close(*db);
    create_table(db, Vec3);
    v := Vec3.{v = float32.[1, 2, 0.5]};
    stored, err := insert(db, v);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.v[2], 0.5);
    expect_equal(raw_int(db, "select length(v) from Vec3"), 12);
    expect_equal(raw_text(db, "select hex(v) from Vec3"), "0000803F000000400000003F");    // IEEE 754, little-endian.
    expect_equal(exec(db, "insert into Vec3(v) values (x'00')").code, cast(s32) C.CONSTRAINT_CHECK);
} @test

ids_round_trip_and_enforce_foreign_keys :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Org, Refs]);
    org := insert_id(db, Org.{name = "x"});
    stored, err := insert(db, Refs.{org = org, maybe = some(org)});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(stored.org == org);
    expect(stored.maybe.value == org);
    ghost: Orm_Id(Org);
    ghost.value = 999;
    _, err2 := insert(db, Refs.{org = ghost});
    expect_equal(err2.code, cast(s32) C.CONSTRAINT_FOREIGNKEY);
} @test

null_into_a_plain_member_is_an_error_naming_it :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table Loose(id integer primary key, name text, n int)");
    exec(db, "insert into Loose values (1, null, 5)");
    Loose :: struct { id: s64; @primary_key name: string; n: int; }
    row, found, err := find(db, Loose, 1);
    expect(!found);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "Loose.name: the value is NULL, but the member is not Orm_Nullable");

    // The binding's own reader still gives empty, for code that relies on it.
    out := query_row(db, Loose, "select * from Loose",, temp);
    expect_equal(out.name, "");
    expect_equal(out.n, 5);
} @test

wrong_storage_class_is_an_error_too :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table Loose2(id integer primary key, name text, n)");
    exec(db, "insert into Loose2 values (1, 'a', 'not a number'), (2, 'b', 2)");
    Loose2 :: struct { id: s64; @primary_key name: string; n: int; }
    _, _, err := find(db, Loose2, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "Loose2.n: the value is TEXT, but the member needs an integer");
    row, found, err2 := find(db, Loose2, 2); defer free_row(*row);
    expect(found);
    expect_equal(row.n, 2);
} @test

// ---- Integers of 2^63 and more ----

Sized :: struct @table(sized) {
    id: s64; @primary_key
    n: s64;
    small: s8;
    byte: u8;
    score: float64;
    raw: u64; @u64_bits
    maybe: Orm_Nullable(s64);
}

Distinct_U64 :: #type,distinct u64;

sized_db :: () -> Sqlite_Db {
    db := memory_db();
    create_table(db, Sized);
    for s64.[-1, 5, S64_LARGEST] insert_id(db, Sized.{n = it, raw = cast,no_check(u64) it});
    return db;
}

S64_LARGEST :: 0x7fff_ffff_ffff_ffff;

// They used to be bound as the negative number with their bits, which other rows may have.
a_large_u64_is_compared_as_the_number_it_is :: (t: *Test) {
    db := sized_db(); defer close(*db);
    five: u64 = 5;
    for u64.[0x8000_0000_0000_0000, 0xffff_ffff_ffff_ffff] {
        big := it;
        maybe := some(big);
        distinct := cast(Distinct_U64) big;
        { n, e := count(db, Sized, #code it.n == big);                      expect_equal(n, 0, e.message); }
        { n, e := count(db, Sized, #code it.n == distinct);                 expect_equal(n, 0, e.message); }
        { n, e := count(db, Sized, #code it.n != big);                      expect_equal(n, 3, e.message); }
        { n, e := count(db, Sized, #code it.n < big);                       expect_equal(n, 3, e.message); }
        { n, e := count(db, Sized, #code big <= it.n);                      expect_equal(n, 0, e.message); }
        { n, e := count(db, Sized, #code it.score < big);                   expect_equal(n, 3, e.message); }
        { n, e := count(db, Sized, #code it.id == big);                     expect_equal(n, 0, e.message); }
        { n, e := count(db, Sized, #code between(it.n, five, big));         expect_equal(n, 2, e.message); }
        { n, e := count(db, Sized, #code is_same(it.n, maybe));             expect_equal(n, 0, e.message); }
        { n, e := count(db, Sized, #code in(it.n, u64.[big, five]));        expect_equal(n, 1, e.message); }
        { n, e := count(db, Sized, #code it.n + 1 < big && it.id < 3);      expect_equal(n, 2, e.message); }
        exec(db, "insert or replace into sized select -1, 0, 0, 0, 0, 0, null");
        exec(db, "insert or replace into sized select -9223372036854775808, 0, 0, 0, 0, 0, null");
        _, found, e := find(db, Sized, big);
        expect(!found && !e.kind, e.message);
        e2 := delete_by_id(db, Sized, big);
        expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
        expect_equal(raw_int(db, "select count(*) from sized"), 5);
        exec(db, "delete from sized where id < 0");
    }
    { n, e := count(db, Sized, #code it.n == five); expect_equal(n, 1, e.message); }
} @test

// There its bits are what is stored.
a_large_u64_against_bits :: (t: *Test) {
    db := sized_db(); defer close(*db);
    all_ones: u64 = 0xffff_ffff_ffff_ffff;
    top: u64 = 0x8000_0000_0000_0000;
    five: u64 = 5;
    { n, e := count(db, Sized, #code it.raw == all_ones);                expect_equal(n, 1, e.message); }
    { n, e := count(db, Sized, #code it.raw == 0xffff_ffff_ffff_ffff);   expect_equal(n, 1, e.message); }
    { n, e := count(db, Sized, #code in(it.raw, u64.[all_ones, five]));  expect_equal(n, 2, e.message); }
    { n, e := count(db, Sized, #code (it.n & top) != 0);                 expect_equal(n, 1, e.message); }
    { n, e := count(db, Sized, #code (it.n & top) == top);               expect_equal(n, 1, e.message); }
    { n, e := count(db, Sized, #code sql("%(it.n) = %all_ones"));        expect_equal(n, 1, e.message); }
    Columns: Orm_Columns(Sized);
    { n, e := count_dynamic(db, Sized, is_in(Columns.raw, u64.[all_ones, five])); expect_equal(n, 2, e.message); }
    { n, e := update_where(db, Sized, #code it.raw = top, #code it.id == 2);      expect_equal(n, 1, e.message); }
    row, found, err := find(db, Sized, 2);
    expect(found && row.raw == top, err.message);
} @test

// A number that doesn't fit used to be stored as another one, or as one that made the row unreadable.
what_does_not_fit_is_not_written :: (t: *Test) {
    db := sized_db(); defer close(*db);
    big: u64 = 0xffff_ffff_ffff_fffe;
    three_hundred := 300;
    minus_one := -1;
    maybe := some(big);
    refused :: (t: *Test, db: Sqlite_Db, n: int, e: Sqlite_Error, wanted: string, loc := #caller_location) {
        expect_equal(n, 0, loc = loc);
        expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH, loc = loc);
        expect_equal(e.message, wanted, loc = loc);
        row, found, err := find(db, Sized, 2);
        expect(found && row.n == 5 && row.byte == 0 && row.small == 0 && !row.maybe.has_value, err.message, loc = loc);
    }
    { n, e := update_where(db, Sized, #code it.n = big, #code it.id == 2);               refused(t, db, n, e, "sized.n: the value 18446744073709551614 does not fit in SQLite's integers, which end at 2^63-1"); }
    { n, e := update_where(db, Sized, #code it.maybe = maybe, #code it.id == 2);         refused(t, db, n, e, "sized.maybe: the value 18446744073709551614 does not fit in SQLite's integers, which end at 2^63-1"); }
    { n, e := update_where(db, Sized, #code it.byte = three_hundred, #code it.id == 2);  refused(t, db, n, e, "sized.byte: the value 300 does not fit in the member, which goes from 0 to 255"); }
    { n, e := update_where(db, Sized, #code it.byte = minus_one, #code it.id == 2);      refused(t, db, n, e, "sized.byte: the value -1 does not fit in the member, which goes from 0 to 255"); }
    { n, e := update_where(db, Sized, #code it.small = three_hundred, #code it.id == 2); refused(t, db, n, e, "sized.small: the value 300 does not fit in the member, which goes from -128 to 127"); }
    { n, e := update_where(db, Sized, #code it.n += big, #code it.id == 2);              refused(t, db, n, e, "`big` is 18446744073709551614, which can't be used here: SQLite's integers end at 2^63-1"); }
    { n, e := update_where(db, Sized, #code it.n = coalesce(it.maybe, big), #code it.id == 2); refused(t, db, n, e, "`big` is 18446744073709551614, which can't be used here: SQLite's integers end at 2^63-1"); }
    { n, e := count(db, Sized, #code it.n + big > 0); expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH); }
    row, err := upsert(db, Sized.{id = 2}, #code it.id, set = #code it.n = big);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    // What fits goes in.
    highest: u64 = S64_LARGEST;
    byte: u64 = 255;
    least := -128;
    n, e := update_where(db, Sized, #code { it.n = highest; it.byte = byte; it.small = least; it.maybe = highest; }, #code it.id == 2);
    expect_equal(n, 1, e.message);
    stored, found, err2 := find(db, Sized, 2);
    expect(found && stored.n == S64_LARGEST && stored.byte == 255 && stored.small == -128 && stored.maybe.value == S64_LARGEST, err2.message);
} @test
