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
    expect_equal(err.message, "profiles.prefs: the JSON could not be read as a Prefs: prefs: expected an object, not `n` (at byte 0)");
    exec(db, "update profiles set prefs = '{\"theme\":\"dark\",\"font_size\":\"12\",\"tags\":[]}'");
    _, _, err = find(db, Profile, 1);
    expect_equal(err.message, "profiles.prefs: the JSON could not be read as a Prefs: prefs.font_size: expected an integer, not a string (at byte 28)");
} @test

json_is_read_from_text_only :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Row :: struct { sizes: [] int; @json }
    rows, err := fetch(db, Row, "select '[1,2]' as sizes");
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows[0].sizes[1], 2);
    for string.["x'5b315d'", "5", "null"] {
        _, bad := fetch(db, Row, tprint("select % as sizes", it));
        expect_equal(bad.kind, Sqlite_Error_Kind.MISMATCH, it);
        expect(begins_with(bad.message, "Row.sizes: the value is "), bad.message);
    }
} @test

Side :: enum u8 { LEFT; RIGHT; }
Corner :: struct { x: int; y: int; }
Layout :: struct @json(rename_all=camelCase) {
    tool_bar: Side;
    side_bar: Side; @json(as_number)
    corner: Corner;  @json(flatten)
    font: string = "Mono"; @json(default)
    last_used: string = "never"; @json(skip)
    tags: [..] string; @json(skip_serializing_if=empty)
    zoom: float64 = 1;
    marks: enum_flags u8 { NEW; OLD; }
}
Screen :: struct @table(screens) {
    id: s64; @primary_key
    layout: Layout; @json
    spare: Orm_Nullable(Layout); @json
    sizes: [] int; @json
}

// The text is what Jacket's module wrote, when the ORM used that.
json_from_before_still_reads :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Screen);
    OLD :: #string END
{"toolBar":"RIGHT","sideBar":1,"x":3,"y":-4,"font":"é\u0001\"","tags":["a"],"zoom":1e-7,"marks":2}
END;
    old := trim(OLD);
    expect_equal(exec(db, "insert into screens(id, layout, sizes) values (1, ?, '[1,2]')", old).kind, Sqlite_Error_Kind.NONE);
    screen, found, err := find(db, Screen, 1);
    defer free_row(*screen);
    expect(found, err.message);
    expect_equal(screen.layout.tool_bar, Side.RIGHT);
    expect_equal(screen.layout.side_bar, Side.RIGHT);
    expect_equal(screen.layout.corner.y, -4);
    expect_equal(screen.layout.font, "é\x01\"");
    expect_equal(screen.layout.last_used, "never");
    expect_equal(screen.layout.tags.count, 1);
    expect(screen.layout.zoom == 1.0e-7);
    expect_equal(screen.sizes[1], 2);
    // And it goes out as the same text.
    expect_equal(update(db, screen).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select layout from screens"), old);
    expect_equal(raw_int(db, "select json_valid(layout, 1) from screens"), 1);
} @test

// What a row holds is all freed by free_row, so a default in it, which is a literal, has to be a copy.
json_defaults_belong_to_the_row :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Screen);
    exec(db, "insert into screens(id, layout, sizes) values (1, '{\"toolBar\":\"LEFT\",\"sideBar\":0,\"x\":0,\"y\":0,\"zoom\":1,\"marks\":0}', '[]')");
    screen, found, err := find(db, Screen, 1);
    expect(found, err.message);
    expect_equal(screen.layout.font, "Mono");
    expect(!screen.spare.has_value);
    array_add(*screen.layout.tags, copy_string("grown"));    // In the row's own allocator.
    copy := copy_row(screen);
    free_row(*screen);
    expect_equal(copy.layout.last_used, "never");
    expect_equal(copy.layout.tags[0], "grown");
    free_row(*copy);
    free_row(*copy);

    rows, err2 := select(db, Screen);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    free_rows(rows);
    stored, err3 := insert(db, Screen.{spare = some(Layout.{})});
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE, err3.message);
    expect_equal(stored.spare.value.font, "Mono");
    free_row(*stored);
} @test

json_that_has_no_text_stores_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Screen);
    zero := 0.0;
    screens: [3] Screen;
    screens[2].layout.zoom = 1 / zero;
    err := insert_many(db, screens);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "screens.layout: the Layout can't be stored as JSON: layout.zoom: infinity has no form in JSON");
    expect_equal(raw_int(db, "select count(*) from screens"), 0);
    screens[2].layout.zoom = zero / zero;
    id, err2 := insert_id(db, screens[2]);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    back, found := find(db, Screen, id);
    defer free_row(*back);
    expect(found && !(back.layout.zoom == back.layout.zoom), "a NaN should come back as one");
} @test

json_paths_follow_the_notes :: (t: *Test) {
    expect_equal(filter_sql(Screen, #code it.layout.corner.x > 1), "((\"layout\" ->> '$.x') > 1)");
    expect_equal(filter_sql(Screen, #code it.layout.tool_bar == .RIGHT), "((\"layout\" ->> '$.toolBar') = 'RIGHT')");
    expect_equal(filter_sql(Screen, #code it.layout.side_bar == .RIGHT), "((\"layout\" ->> '$.sideBar') = 1)");
    db := memory_db(); defer close(*db);
    create_table(db, Screen);
    insert_many(db, Screen.[.{layout = .{tool_bar = .RIGHT}}, .{layout = .{side_bar = .RIGHT, corner = .{5, 6}, marks = .OLD}}]);
    wanted := Side.RIGHT;
    n, err := count(db, Screen, #code it.layout.tool_bar == wanted);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(n, 1);
    n, err = count(db, Screen, #code it.layout.side_bar == wanted && it.layout.corner.y == 6 && it.layout.marks & .OLD != 0);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(n, 1);
} @test

// The JSON procedures stay the ORM's own.
#assert !#exists(json_text) "json_text is visible to whoever imports sqlite/orm";
#assert !#exists(json_read) "json_read is visible to whoever imports sqlite/orm";
#assert !#exists(json_problem) "json_problem is visible to whoever imports sqlite/orm";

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

interpolated_values_cannot_inject :: (t: *Test) {
    db := users_db(); defer close(*db);
    evil := "'; drop table plain_users; --";
    rows, err := query(db, Plain_User, "select * from plain_users where full_name = %evil"); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 0);
    expect_equal(raw_int(db, "select count(*) from plain_users"), 3);
} @test
