// Stage 7: the dynamic builder, projections, JSON, codecs, interpolation.

Plain_User :: struct @table(plain_users) {
    id: s64; @primary_key
    name: string; @column(full_name)
    age: int;
    nick: Orm_Nullable(string);
    state: Status;
    bio: string;
}

Contact :: Orm_Partial(Plain_User, "id, name");
Reader_Only :: Orm_Partial(Plain_User, "name, age");

users_db :: () -> Sqlite_Db {
    db := memory_db();
    create_table(db, Plain_User);
    exec(db, #string SQL
        insert into plain_users(id, full_name, age, nick, state, bio) values
            (1, 'Ada', 36, 'A', 0, 'long text'), (2, 'Bob', 25, null, 5, 'more'), (3, 'Cleo', 10, null, 0, 'text');
    SQL);
    return db;
}

dynamic_filters_bind_their_values :: (t: *Test) {
    db := users_db(); defer close(*db);
    Users: Orm_Columns(Plain_User);
    min := 20;
    q := Users.age > min;
    expect_equal(q.sql, "(\"age\" > ?)");
    expect_equal(q.values[0].integer, 20);
    name := "Ada";
    q = q & (Users.name == name);
    expect_equal(q.sql, "((\"age\" > ?) AND (\"full_name\" = ?))");
    expect_equal(q.values.count, 2);
    expect_equal(q.values[1].text, "Ada");
    rows, err := select_dynamic(db, Plain_User, q); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 1);
    expect_equal(rows[0].bio, "long text");
} @test

dynamic_filters_compose :: (t: *Test) {
    db := users_db(); defer close(*db);
    Users: Orm_Columns(Plain_User);
    a := select_dynamic(db, Plain_User, sorted(any_of(Users.age < 15, Users.age > 30), Users.age, .DESC)); defer free_rows(a);
    expect_equal(a.count, 2);
    expect_equal(a[0].id, 1);
    b := select_dynamic(db, Plain_User, all_of(Users.age > 5, Users.state == Status.ACTIVE)); defer free_rows(b);
    expect_equal(b.count, 2);
    c := select_dynamic(db, Plain_User, not_of(Users.age > 5)); defer free_rows(c);
    expect_equal(c.count, 0);
    d := select_dynamic(db, Plain_User, is_null(Users.nick)); defer free_rows(d);
    expect_equal(d.count, 2);
    e := select_dynamic(db, Plain_User, matches(Users.name, "%o%")); defer free_rows(e);
    expect_equal(e.count, 2);
    f := select_dynamic(db, Plain_User, limited(sorted(every_row(Plain_User), Users.id), 1, offset = 1)); defer free_rows(f);
    expect_equal(f[0].id, 2);
} @test

an_empty_dynamic_filter_must_say_so :: (t: *Test) {
    db := users_db(); defer close(*db);
    empty: Orm_Expr(Plain_User);
    rows, err := select_dynamic(db, Plain_User, empty);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect(contains(err.message, "every_row(Plain_User)"), err.message);
    expect_equal(rows.count, 0);
    none: [] Orm_Expr(Plain_User);
    _, err2 := select_dynamic(db, Plain_User, all_of(..none));
    expect_equal(err2.kind, Sqlite_Error_Kind.MISUSE);
    all, err3 := select_dynamic(db, Plain_User, every_row(Plain_User)); defer free_rows(all);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE);
    expect_equal(all.count, 3);
} @test

dynamic_values_cannot_inject :: (t: *Test) {
    db := users_db(); defer close(*db);
    Users: Orm_Columns(Plain_User);
    evil := "'; drop table plain_users; --";
    rows, err := select_dynamic(db, Plain_User, Users.name == evil); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 0);
    expect_equal(raw_int(db, "select count(*) from plain_users"), 3);
} @test

partial_is_a_real_struct_with_the_parents_table :: (t: *Test) {
    expect_equal(size_of(Contact), 24);
    expect_equal(table_name(Contact), "plain_users");
    columns := model_columns(Contact,, temp);
    expect_equal(columns.count, 2);
    expect_equal(columns[1].name, "full_name");    // Notes come along.
    expect(columns[0].primary_key);
} @test

partial_reads_only_its_columns :: (t: *Test) {
    db := users_db(); defer close(*db);
    rows, err := select(db, Contact, #code it.id > 1, order_by = #code it.id); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 2);
    expect_equal(rows[0].name, "Bob");
    // Prove it from SQL: a filter on a member it doesn't have is an error at compile time (see compile_fail), and the
    // SELECT names just two columns.
    expect_equal(to_sql(Contact), "SELECT \"id\", \"full_name\" FROM \"plain_users\"");
} @test

partial_update_leaves_other_columns_alone :: (t: *Test) {
    db := users_db(); defer close(*db);
    expect_equal(update(db, Contact.{id = 1, name = "Ada L."}).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select full_name from plain_users where id = 1"), "Ada L.");
    expect_equal(raw_int(db, "select age from plain_users where id = 1"), 36);
    expect_equal(raw_text(db, "select bio from plain_users where id = 1"), "long text");
} @test

partial_without_a_key_can_still_read :: (t: *Test) {
    db := users_db(); defer close(*db);
    rows, err := select(db, Reader_Only, order_by = #code desc(it.age), limit = 1); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows[0].name, "Ada");
} @test

Prefs :: struct { theme: string; font_size: int; tags: [] string; }
Profile :: struct @table(profiles) {
    id: s64; @primary_key
    prefs: Prefs; @json
    maybe: Orm_Nullable(Prefs); @json
}

json_round_trips :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Profile);
    stored, err := insert(db, Profile.{prefs = .{theme = "dark", font_size = 12, tags = string.["a", "b"]}});
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(stored.prefs.theme, "dark");
    expect_equal(stored.prefs.font_size, 12);
    expect_equal(stored.prefs.tags.count, 2);
    expect_equal(stored.prefs.tags[1], "b");
    expect(!stored.maybe.has_value);
    // Inspect it from SQL.
    expect_equal(raw_text(db, "select prefs ->> '$.theme' from profiles"), "dark");
    expect_equal(raw_int(db, "select prefs ->> '$.font_size' from profiles"), 12);
    expect_equal(raw_int(db, "select json_array_length(prefs, '$.tags') from profiles"), 2);
    expect_equal(raw_int(db, "select maybe is null from profiles"), 1);
    // Survives temporary storage, since it's the caller's now.
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(stored.prefs.tags[0], "a");
} @test

json_paths_in_filters :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Profile);
    exec(db, #string SQL
        insert into profiles(id, prefs) values
            (1, '{"theme":"dark","font_size":12,"tags":[]}'), (2, '{"theme":"light","font_size":9,"tags":[]}');
    SQL);
    expect_equal(filter_sql(Profile, #code it.prefs.font_size > 10), "((\"prefs\" ->> '$.font_size') > 10)");
    size := 10;
    rows, err := select(db, Profile, #code it.prefs.font_size > size); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 1);
    expect_equal(rows[0].id, 1);
    other := select(db, Profile, #code it.prefs.theme == "light"); defer free_rows(other);
    expect_equal(other[0].id, 2);
} @test

nullable_json_with_a_value_and_copies :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Profile);
    stored, err := insert(db, Profile.{prefs = .{theme = "a"}, maybe = some(Prefs.{theme = "b", tags = string.["x"]})});
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect(stored.maybe.has_value);
    expect_equal(stored.maybe.value.tags[0], "x");
    expect_equal(raw_text(db, "select maybe ->> '$.theme' from profiles"), "b");
    each_err: Sqlite_Error;
    kept: Profile;
    for each(db, Profile, error = *each_err) kept = copy_row(it);
    defer free_row(*kept);
    expect_equal(each_err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kept.maybe.value.theme, "b");
} @test

invalid_json_is_an_error_value :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Profile);
    // The CHECK refuses it, so a table made some other way is how it could arrive.
    expect_equal(exec(db, "insert into profiles(id, prefs) values (1, 'not json')").code, cast(s32) C.CONSTRAINT_CHECK);
    exec(db, "PRAGMA ignore_check_constraints = ON");
    exec(db, "insert into profiles(id, prefs) values (1, 'not json')");
    row, found, err := find(db, Profile, 1);
    expect(!found);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect(contains(err.message, "profiles.prefs: the JSON could not be read as a Prefs"), err.message);
} @test

Money :: struct {
    cents: s64;
    SQL_TYPE :: "INTEGER";
    sql_encode :: (m: Money) -> s64 { return m.cents; }
    sql_decode :: (raw: s64) -> Money { return .{raw}; }
}
Priced :: struct @table(priced) { id: s64; @primary_key price: Money; maybe: Orm_Nullable(Money); }

codecs_choose_their_own_storage :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Priced);
    expect_equal(raw_text(db, "select type from pragma_table_info('priced') where name = 'price'"), "INTEGER");
    stored, err := insert(db, Priced.{price = .{250}, maybe = some(Money.{5})});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.price.cents, 250);
    expect_equal(stored.maybe.value.cents, 5);
    expect_equal(raw_int(db, "select price from priced"), 250);
    limit := Money.{100};
    rows := select(db, Priced, #code it.price > limit); defer free_rows(rows);
    expect_equal(rows.count, 1);
} @test

interpolated_holes_are_bound :: (t: *Test) {
    db := users_db(); defer close(*db);
    min := 20;
    who := "A%";
    rows, err := query(db, Plain_User, "select * from plain_users where age > %min and full_name like %who");
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 1);
    expect_equal(rows[0].id, 1);

    a := query(db, Plain_User, "select * from plain_users where age > %(min + 10)"); defer free_rows(a);
    expect_equal(a.count, 1);
    list := int.[0, 30];
    b := query(db, Plain_User, "select * from plain_users where age > %list[1]"); defer free_rows(b);
    expect_equal(b.count, 1);
    user := Plain_User.{age = 30};
    c := query(db, Plain_User, "select * from plain_users where age > %user.age"); defer free_rows(c);
    expect_equal(c.count, 1);
} @test

percent_in_quotes_stays_and_doubled_is_modulo :: (t: *Test) {
    db := users_db(); defer close(*db);
    min := 0;
    a, err := query(db, Plain_User, "select * from plain_users where full_name like 'A%' and age > %min"); defer free_rows(a);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(a.count, 1);
    b, err2 := query(db, Plain_User, "select * from plain_users where age %% 2 = 1 and age > %min"); defer free_rows(b);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(b.count, 1);
    expect_equal(b[0].id, 2);
} @test

Hole_Row :: struct { a: s64; b: string; }

holes_calls: int;
next_hole :: (text: string) -> int { holes_calls += 1; return holes_calls * 10 + text.count; }

holes_are_the_caller_s_code :: (t: *Test) {
    connection := memory_db(); defer close(*connection);
    // Names that query's own body uses mean the caller's here.
    db, sql, args, rows, err, HOLE_0, HOLE_1 := 1, 2, 3, 4, 5, 6, 7;
    got, e := query(connection, Hole_Row, "select %db * 1000000 + %sql * 100000 + %args * 10000 + %rows * 1000 + %err * 100 + %HOLE_1 * 10 + %HOLE_0 as a, 'x' as b");
    defer free_rows(got);
    expect_equal(e.kind, Sqlite_Error_Kind.NONE);
    require(got.count == 1);
    expect_equal(got[0].a, 1234576);

    // Once each, left to right, with brackets and a quoted bracket inside.
    holes_calls = 0;
    once, e2 := query(connection, Hole_Row, "select %(next_hole(\")]\")) * 100 + %(next_hole(\"abc\")) as a, 'x' as b"); defer free_rows(once);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(holes_calls, 2);
    require(once.count == 1);
    expect_equal(once[0].a, 12 * 100 + 23);

    for int.[5, 6] {
        each_one := query(connection, Hole_Row, "select %it as a, 'x' as b"); defer free_rows(each_one);
        require(each_one.count == 1);
        expect_equal(each_one[0].a, it);
    }
} @test

percents_that_are_not_holes :: (t: *Test) {
    db := memory_db(); defer close(*db);
    n := 7;
    // In quotes, names in double quotes and comments, %n is text.
    a, e := query(db, Hole_Row, "select %n as a, '%n''%n' as b /* %n */ -- %n\n"); defer free_rows(a);
    expect_equal(e.kind, Sqlite_Error_Kind.NONE);
    require(a.count == 1);
    expect_equal(a[0].a, 7);
    expect_equal(a[0].b, "%n'%n");
    // With no holes, % and ? take the arguments in order.
    b, e2 := query(db, Hole_Row, "select % * 10 + ? as a, % as b", 4, 2, "z"); defer free_rows(b);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE);
    require(b.count == 1);
    expect_equal(b[0].a, 42);
    expect_equal(b[0].b, "z");
    values := Any.[4, 2, "z"];
    c, e3 := query(db, Hole_Row, "select % * 10 + ? as a, % as b", ..values); defer free_rows(c);
    expect_equal(e3.kind, Sqlite_Error_Kind.NONE);
    require(c.count == 1);
    expect_equal(c[0].a, 42);
} @test

interpolated_values_cannot_inject :: (t: *Test) {
    db := users_db(); defer close(*db);
    evil := "'; drop table plain_users; --";
    rows, err := query(db, Plain_User, "select * from plain_users where full_name = %evil"); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 0);
    expect_equal(raw_int(db, "select count(*) from plain_users"), 3);
} @test
