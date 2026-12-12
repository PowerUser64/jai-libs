// Known results from SQL with obvious answers, and every path a value can take in and out.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sqlite";
C :: Sqlite_C;

// An allocator that counts what it's asked for.
Counting :: struct { allocations: int; inner: Allocator; }

counting_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    state := cast(*Counting) data;
    if mode == .ALLOCATE || mode == .RESIZE state.allocations += 1;
    return state.inner.proc(mode, size, old_size, old_memory, state.inner.data);
}

memory_db :: () -> Sqlite_Db {
    db, err := open_sqlite(":memory:");
    assert(err.kind == .NONE, err.message);
    return db;
}

Color :: enum u8 { RED; GREEN :: 7; }

version_matches_header_and_extern_global :: (t: *Test) {
    expect_equal(sqlite_version(), "3.54.1");
    expect_equal(sqlite_version_number(), 3054001);
    expect_equal(sqlite_version(), C.VERSION);
    // The extern `sqlite3_version` array must be the library's, not a new zeroed Jai variable.
    expect_equal(to_string(C.version.data), "3.54.1");
    expect_equal(to_string(C.sourceid()), C.SOURCE_ID);
} @test

temp_directory_global_is_the_librarys :: (t: *Test) {
    // Unset by default. The pragma writes the library's global, so a copy on the Jai side would stay null.
    expect(C.temp_directory == null);
    expect(C.data_directory == null);
    db := memory_db(); defer close(*db);
    expect_equal(exec(db, "pragma temp_store_directory = '.'").kind, Sqlite_Error_Kind.NONE);
    expect(C.temp_directory != null);
    expect_equal(to_string(C.temp_directory), ".");
    expect_equal(exec(db, "pragma temp_store_directory = ''").kind, Sqlite_Error_Kind.NONE);
    expect(C.temp_directory == null);
} @test

compile_options_are_what_we_built :: (t: *Test) {
    db := memory_db(); defer close(*db);
    for string.["ENABLE_FTS5", "ENABLE_MATH_FUNCTIONS", "OMIT_LOAD_EXTENSION", "THREADSAFE=1", "DQS=0"] {
        expect_equal(C.compileoption_used(temp_c_string(it)), 1);
    }
    // Double-quoted strings are off, so this is a missing column rather than the text 'nope'.
    _, err := query_value(db, string, "select \"nope\"",, temp);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "no such column"));
} @test

arithmetic_has_known_results :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(query_value(db, int, "select 6 * 7"), 42);
    expect_equal(query_value(db, int, "select 7 / 2"), 3);
    expect_equal(query_value(db, int, "select -7 % 3"), -1);
    expect_equal(query_value(db, float64, "select 7.0 / 2"), 3.5);
    expect_equal(query_value(db, string, "select 'a' || 'b' || 1",, temp), "ab1");
    expect_equal(query_value(db, string, "select hex(x'ff00')",, temp), "FF00");
    expect_equal(query_value(db, string, "select typeof(1.5)",, temp), "real");
    expect_equal(query_value(db, int, "select length('hello')"), 5);
    expect_equal(query_value(db, string, "select date('2024-03-01', '-1 day')",, temp), "2024-02-29");
    expect_equal(query_value(db, int, "select unixepoch('2000-01-01')"), 946684800);
} @test

integers_keep_every_bit :: (t: *Test) {
    db := memory_db(); defer close(*db);
    largest: s64 = 9223372036854775807;
    smallest: s64 = -9223372036854775807 - 1;
    expect_equal(query_value(db, int, "select ?", largest), largest);
    expect_equal(query_value(db, int, "select ?", smallest), smallest);
    expect_equal(query_value(db, string, "select ?", largest,, temp), "9223372036854775807");
    // Beyond 2^53 a double would have rounded this.
    expect_equal(query_value(db, int, "select ? + 2", cast(s64) 9007199254740991), 9007199254740993);
} @test

bind_takes_every_number_width :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select ?, typeof(?1)");
    defer close(*q);
    check :: (q: Sqlite_Stmt, value: $T, expected: int, type: string) #expand {
        expect_equal(bind(q, 1, value).kind, Sqlite_Error_Kind.NONE);
        has_row := step(q);
        expect(has_row);
        expect_equal(column(q, 0, int), expected);
        expect_equal(column(q, 1, string), type);
        reset(q);
    }
    check(q, cast(s8) -8, -8, "integer");
    check(q, cast(s16) -1600, -1600, "integer");
    check(q, cast(s32) -32000000, -32000000, "integer");
    check(q, cast(s64) -64, -64, "integer");
    check(q, cast(u8) 200, 200, "integer");
    check(q, cast(u16) 60000, 60000, "integer");
    check(q, cast(u32) 4000000000, 4000000000, "integer");
    check(q, cast(u64) 5000000000, 5000000000, "integer");
    check(q, true, 1, "integer");
    check(q, false, 0, "integer");
    check(q, Color.GREEN, 7, "integer");
    check(q, 42, 42, "integer");
} @test

column_reads_every_width :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select 200, -5, 3.5, 1, 7");
    defer close(*q);
    has_row := step(q);
    expect(has_row);
    expect_equal(column(q, 0, u8), cast(u8) 200);
    expect_equal(column(q, 0, s32), cast(s32) 200);
    expect_equal(column(q, 1, s8), cast(s8) -5);
    expect_equal(column(q, 1, s16), cast(s16) -5);
    expect_equal(column(q, 2, float64), 3.5);
    expect_equal(column(q, 2, float32), cast(float32) 3.5);
    expect_equal(column(q, 3, bool), true);
    expect_equal(column(q, 4, Color), Color.GREEN);
    // Asked for by name, ignoring case; and SQLite converts where it can.
    expect_equal(column(q, 2, string), "3.5");
    expect_equal(column(q, "200", int), 200);
    expect_equal(column(q, "NOT THERE", int), 0);
} @test

floats_are_exact_through_bind :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select ? = 0.1, ?1");
    defer close(*q);
    bind(q, 1, 0.1);
    step(q);
    expect_equal(column(q, 0, int), 1);
    expect_equal(column(q, 1, float64), cast(float64) 0.1);
    reset(q);

    // By name a literal is just as exact, and an integer literal stays an integer.
    r := prepare(db, "select :x = 0.1, typeof(:y)");
    defer close(*r);
    bind(r, ":x", 0.1);
    bind(r, ":y", 1);
    step(r);
    expect_equal(column(r, 0, int), 1);
    expect_equal(column(r, 1, string), "integer");

    // `..Any` needs its float64-ness spelled out; see bind_all.
    tenth: float64 = 0.1;
    expect_equal(query_value(db, int, "select ? = 0.1", tenth), 1);
    expect_equal(query_value(db, int, "select ? = 0.1", cast(float64) 0.1), 1);
    expect_equal(query_value(db, float64, "select ?", cast(float32) 0.5), 0.5);
} @test

variadic_args_cover_every_type :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table v(a, b, c, d, e, f, g)");
    bytes := u8.[1, 2, 3];
    view: [] u8 = bytes;
    expect_equal(exec(db, "insert into v values (?, ?, ?, ?, ?, ?, ?)", 1, "two", 3.5, view, SQL_NULL, true, Color.GREEN).kind, Sqlite_Error_Kind.NONE);
    q := prepare(db, "select typeof(a), typeof(b), typeof(c), typeof(d), typeof(e), f, g, hex(d) from v");
    defer close(*q);
    has_row := step(q);
    expect(has_row);
    expect_equal(column(q, 0, string), "integer");
    expect_equal(column(q, 1, string), "text");
    expect_equal(column(q, 2, string), "real");
    expect_equal(column(q, 3, string), "blob");
    expect_equal(column(q, 4, string), "null");
    expect_equal(column(q, 5, int), 1);
    expect_equal(column(q, 6, int), 7);
    expect_equal(column(q, 7, string), "010203");

    // Fixed and dynamic byte arrays are blobs too.
    expect_equal(query_value(db, string, "select hex(?)", bytes,, temp), "010203");
    dynamic: [..] u8;
    defer array_free(dynamic);
    array_add(*dynamic, 9, 8);
    expect_equal(query_value(db, string, "select hex(?)", dynamic,, temp), "0908");

    // A null pointer is NULL.
    p: *int;
    expect_equal(query_value(db, string, "select typeof(?)", p,, temp), "null");
} @test

null_is_distinct_from_zero_and_empty :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select null, 0, '', x''");
    defer close(*q);
    step(q);
    expect(is_null(q, 0));
    expect(!is_null(q, 1));
    expect(!is_null(q, 2));
    expect(!is_null(q, 3));
    expect_equal(column_type(q, 0), Sqlite_Column_Type.NULL);
    expect_equal(column_type(q, 1), Sqlite_Column_Type.INTEGER);
    expect_equal(column_type(q, 2), Sqlite_Column_Type.TEXT);
    expect_equal(column_type(q, 3), Sqlite_Column_Type.BLOB);
    expect_equal(column(q, 0, int), 0);
    expect_equal(column(q, 0, string), "");
    expect_equal(column_or(q, 0, -1), -1);
    expect_equal(column_or(q, 1, -1), 0);
    expect_equal(column_or(q, 0, "fallback"), "fallback");
    expect_equal(column_or(q, 2, "fallback"), "");

    // Empty values bound from Jai stay empty, even with no data pointer.
    s: string;
    b: [] u8;
    expect_equal(query_value(db, string, "select typeof(?)", s,, temp), "text");
    expect_equal(query_value(db, string, "select typeof(?)", b,, temp), "blob");
    expect_equal(query_value(db, string, "select typeof(?)", "",, temp), "text");
    expect_equal(query_value(db, string, "select typeof(?)", SQL_NULL,, temp), "null");

    n := prepare(db, "select typeof(?)");
    defer close(*n);
    bind(n, 1, SQL_NULL);
    step(n);
    expect_equal(column(n, 0, string), "null");
} @test

values_of_any_type_round_trip :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select 1, 2.5, 'three', x'04', null");
    defer close(*q);
    step(q);
    v := column(q, 0, Sqlite_Value);
    expect_equal(v.type, Sqlite_Column_Type.INTEGER);
    expect_equal(v.integer, 1);
    v = column(q, 1, Sqlite_Value);
    expect_equal(v.type, Sqlite_Column_Type.FLOAT);
    expect_equal(v.real, 2.5);
    v = column(q, 2, Sqlite_Value);
    expect_equal(v.type, Sqlite_Column_Type.TEXT);
    expect_equal(v.text, "three");
    v = column(q, 3, Sqlite_Value);
    expect_equal(v.type, Sqlite_Column_Type.BLOB);
    expect_equal(v.blob.count, 1);
    expect_equal(v.blob[0], cast(u8) 4);
    v = column(q, 4, Sqlite_Value);
    expect_equal(v.type, Sqlite_Column_Type.NULL);

    // And straight back in.
    r := prepare(db, "select typeof(?), ?1");
    defer close(*r);
    text: Sqlite_Value;
    text.type = .TEXT;
    text.text = "x";
    bind(r, 1, text);
    step(r);
    expect_equal(column(r, 0, string), "text");
    expect_equal(column(r, 1, string), "x");
} @test

blobs_keep_all_256_bytes :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table b(data blob)");
    bytes: [256] u8;
    for * bytes it.* = cast(u8) it_index;
    view: [] u8 = bytes;
    expect_equal(exec(db, "insert into b values (?)", view).kind, Sqlite_Error_Kind.NONE);

    expect_equal(query_value(db, int, "select length(data) from b"), 256);
    expect_equal(query_value(db, string, "select substr(hex(data), 1, 8) from b",, temp), "00010203");
    expect_equal(query_value(db, string, "select substr(hex(data), 505) from b",, temp), "FCFDFEFF");
    out := query_value(db, [] u8, "select data from b",, temp);
    expect_equal(out.count, 256);
    for out expect_equal(it, cast(u8) it_index);

    // Text with a NUL inside keeps its length through bind and column.
    with_nul := "a\0b";
    expect_equal(query_value(db, string, "select ?", with_nul,, temp).count, 3);

    // The binding is a copy, unless asked otherwise.
    q := prepare(db, "select hex(?)");
    defer close(*q);
    scratch := u8.[1, 2];
    scratch_view: [] u8 = scratch;
    bind(q, 1, scratch_view);
    scratch[0] = 9;
    step(q);
    expect_equal(column(q, 0, string), "0102");
    reset(q);
    bind_static(q, 1, scratch_view);
    step(q);
    expect_equal(column(q, 0, string), "0902");
} @test

blob_stream_reads_and_writes_in_place :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table b(id integer primary key, data blob)");
    insert := prepare(db, "insert into b values (5, ?)");
    defer close(*insert);
    bind_zeroblob(insert, 1, 8);
    expect_equal(exec(insert).kind, Sqlite_Error_Kind.NONE);

    stream, err := blob_open(db, "b", "data", 5, writable = true);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(blob_size(stream), 8);
    patch := u8.[0xAA, 0xBB];
    patch_view: [] u8 = patch;
    expect_equal(blob_write(stream, patch_view, 3).kind, Sqlite_Error_Kind.NONE);
    expect_equal(blob_write(stream, patch_view, 7).kind, Sqlite_Error_Kind.ERROR);    // past the end

    back: [2] u8;
    back_view: [] u8 = back;
    expect_equal(blob_read(stream, back_view, 3).kind, Sqlite_Error_Kind.NONE);
    expect_equal(back[0], cast(u8) 0xAA);
    expect_equal(back[1], cast(u8) 0xBB);
    expect_equal(blob_read(stream, back_view, 7).kind, Sqlite_Error_Kind.ERROR);
    close(*stream);
    close(*stream);

    expect_equal(query_value(db, string, "select hex(data) from b",, temp), "000000AABB000000");

    _, missing := blob_open(db, "b", "data", 99);
    expect_equal(missing.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(missing.message, "no such rowid"));
} @test

rows_iterates_breaks_and_reruns :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "with recursive n(x) as (select 1 union all select x + 1 from n where x < 5) select x from n");
    defer close(*q);

    sum := 0;
    count := 0;
    for row: rows(*q) {
        expect_equal(it_index, count);
        sum += column(row, 0, int);
        count += 1;
    }
    expect_equal(sum, 15);
    expect_equal(count, 5);
    expect_equal(q.error.kind, Sqlite_Error_Kind.NONE);

    // `continue` must not lose count, and `break` must leave the statement ready.
    seen := 0;
    for row: rows(*q) {
        seen = it_index;
        if it_index == 1 continue;
        if column(row, 0, int) == 3 break;
    }
    expect_equal(seen, 2);

    again := 0;
    for row: rows(*q) again += 1;
    expect_equal(again, 5);
} @test

rows_reports_failure_after_the_loop :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select abs(x) from (select 1 as x union all select -9223372036854775807 - 1)");
    defer close(*q);
    seen := 0;
    for row: rows(*q) seen += 1;
    expect_equal(seen, 1);
    expect_equal(q.error.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(q.error.message, "integer overflow");

    closed: Sqlite_Stmt;
    for row: rows(*closed) expect(false);
    expect_equal(closed.error.kind, Sqlite_Error_Kind.MISUSE);
} @test

statement_details :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table t(a integer primary key, b)");

    q, tail, err := prepare_next(db, "select a as first, b from t where a = :a and b = @b; select 2");
    defer close(*q);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(trim(tail), "select 2");
    expect_equal(column_count(q), 2);
    expect_equal(column_name(q, 0), "first");
    expect_equal(column_index(q, "FIRST"), 0);
    expect_equal(column_index(q, "b"), 1);
    expect_equal(column_index(q, "nope"), -1);
    expect_equal(parameter_count(q), 2);
    expect_equal(parameter_index(q, ":a"), 1);
    expect_equal(parameter_index(q, "@b"), 2);
    expect_equal(parameter_index(q, ":nope"), 0);
    expect(is_readonly(q));

    bind(q, ":a", 1);
    bind(q, "@b", "x");
    expect_equal(expanded_sql(q), "select a as first, b from t where a = 1 and b = 'x';");
    clear_bindings(q);
    expect_equal(expanded_sql(q), "select a as first, b from t where a = NULL and b = NULL;");

    i := prepare(db, "insert into t(b) values (?)");
    defer close(*i);
    expect(!is_readonly(i));
    expect_equal(sql_text(i), "insert into t(b) values (?)");

    expect_equal(exec(i, "x").kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(i, "y").kind, Sqlite_Error_Kind.NONE);
    expect_equal(last_insert_rowid(db), 2);
    expect_equal(changes(db), 1);
    expect_equal(exec(db, "update t set b = 'z'").kind, Sqlite_Error_Kind.NONE);
    expect_equal(changes(db), 2);
    expect_equal(total_changes(db), 4);
} @test

Person :: struct {
    name: string;
    age: int;
    height: float32;
    nickname: string = "none";
    active: bool;
    tag: Color;
    photo: [] u8;
    KIND :: "person";
}

struct_rows_map_by_name :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table p(name text, age int, height real, active int, tag int, photo blob, ignored int)");
    insert := prepare(db, "insert into p(name, age, height, active, tag, photo) values (:name, :age, :height, :active, :tag, :photo)");
    defer close(*insert);

    photo := u8.[5, 6];
    ada: Person;
    ada.name = "Ada";
    ada.age = 36;
    ada.height = 1.5;
    ada.active = true;
    ada.tag = .GREEN;
    ada.photo = photo;
    expect_equal(bind_struct(insert, ada).kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(insert).kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(insert, "Alan", 41, 1.75, false, 0, SQL_NULL).kind, Sqlite_Error_Kind.NONE);

    p, err := query_row(db, Person, "select NAME, age, height, active, tag, photo, ignored from p order by age",, temp);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(p.name, "Ada");
    expect_equal(p.age, 36);
    expect_equal(p.height, cast(float32) 1.5);
    expect_equal(p.active, true);
    expect_equal(p.tag, Color.GREEN);
    expect_equal(p.photo.count, 2);
    expect_equal(p.photo[1], cast(u8) 6);
    expect_equal(p.nickname, "none");    // No such column, so the default stays.

    people, all_err := query_all(db, Person, "select name, age from p where age > ? order by age desc", 1,, temp);
    expect_equal(all_err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(people.count, 2);
    expect_equal(people[0].name, "Alan");
    expect_equal(people[1].name, "Ada");

    q := prepare(db, "select name, age from p order by age");
    defer close(*q);
    names: [2] string;
    for row: rows(*q) names[it_index] = copy_temporary(row_as(row, Person).name);
    expect_equal(names[0], "Ada");
    expect_equal(names[1], "Alan");

    _, none := query_row(db, Person, "select name from p where age = 0",, temp);
    expect_equal(none.kind, Sqlite_Error_Kind.DONE);

    // A parameter without a member, or without a name, is reported.
    missing := prepare(db, "select :not_a_member");
    defer close(*missing);
    expect_equal(bind_struct(missing, ada).kind, Sqlite_Error_Kind.RANGE);
    positional := prepare(db, "select ?");
    defer close(*positional);
    expect_equal(bind_struct(positional, ada).kind, Sqlite_Error_Kind.RANGE);
} @test

copy_temporary :: (s: string) -> string {
    out: string;
    out.count = s.count;
    out.data = talloc(s.count);
    memcpy(out.data, s.data, s.count);
    return out;
}

backup_copies_a_whole_database :: (t: *Test) {
    source := memory_db(); defer close(*source);
    target := memory_db(); defer close(*target);
    exec(source, "create table t(a); insert into t values (1), (2), (3)");
    expect_equal(backup(source, target).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(target, int, "select sum(a) from t"), 6);
} @test

fts5_ranks_and_matches :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(exec(db, "create virtual table docs using fts5(title, body)").kind, Sqlite_Error_Kind.NONE);
    insert := prepare(db, "insert into docs values (?, ?)");
    defer close(*insert);
    exec(insert, "jai", "a programming language for games");
    exec(insert, "sqlite", "an embedded database engine");
    exec(insert, "fts", "full text search for the database in the database");

    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'database'"), 2);
    // The document that says it twice in fewer other words ranks first.
    expect_equal(query_value(db, string, "select title from docs where docs match 'database' order by rank",, temp), "fts");
    expect_equal(query_value(db, string, "select title from docs where docs match 'program*'",, temp), "jai");
    expect_equal(query_value(db, string, "select snippet(docs, 1, '[', ']', '', 3) from docs where docs match 'embedded'",, temp), "an [embedded] database");
    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'title:sqlite AND engine'"), 1);

    _, err := query_value(db, int, "select count(*) from docs where docs match 'AND AND'");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "fts5"));
} @test

json_functions_work :: (t: *Test) {
    db := memory_db(); defer close(*db);
    doc := #string END
{"name": "Ada", "langs": ["en", "fr"], "n": 3.5, "nested": {"ok": true}}
END;
    expect_equal(query_value(db, int, "select json_valid(?)", doc), 1);
    expect_equal(query_value(db, int, "select json_valid('{oops')"), 0);
    expect_equal(query_value(db, string, "select json_extract(?, '$.name')", doc,, temp), "Ada");
    expect_equal(query_value(db, string, "select ? ->> '$.langs[1]'", doc,, temp), "fr");
    expect_equal(query_value(db, float64, "select json_extract(?, '$.n')", doc), 3.5);
    expect_equal(query_value(db, int, "select json_array_length(?, '$.langs')", doc), 2);
    expect_equal(query_value(db, int, "select count(*) from json_each(?, '$.langs')", doc), 2);
    expect_equal(query_value(db, string, "select json_object('a', 1, 'b', json_array(2, 3))",, temp), "{\"a\":1,\"b\":[2,3]}");
    expect_equal(query_value(db, string, "select json_group_array(x) from (select 1 as x union all select 2)",, temp), "[1,2]");
    expect_equal(query_value(db, string, "select json_set('{\"a\":1}', '$.b', 2)",, temp), "{\"a\":1,\"b\":2}");
} @test

math_functions_work :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(query_value(db, float64, "select sqrt(16)"), 4.0);
    expect_equal(query_value(db, float64, "select pow(2, 10)"), 1024.0);
    expect_equal(query_value(db, float64, "select floor(2.5)"), 2.0);
    expect_equal(query_value(db, float64, "select log10(1000)"), 3.0);
    expect_equal(query_value(db, int, "select round(pi() * 100000)"), 314159);
} @test
