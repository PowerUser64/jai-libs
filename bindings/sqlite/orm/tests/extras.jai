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

// None of no conditions is true, so no row. Joined to another condition it used to add nothing, which is every row of that.
any_of_no_conditions_is_no_row :: (t: *Test) {
    db := users_db(); defer close(*db);
    Users: Orm_Columns(Plain_User);
    none: [] Orm_Expr(Plain_User);
    matching :: (db: Sqlite_Db, q: Orm_Expr(Plain_User), loc := #caller_location) -> int {
        rows, err := select_dynamic(db, Plain_User, q); defer free_rows(rows);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message, loc = loc);
        n, err2 := count_dynamic(db, Plain_User, q);
        expect_equal(n, rows.count, err2.message, loc = loc);
        return n;
    }
    expect_equal(matching(db, any_of(..none)), 0);
    expect_equal(matching(db, every_row(Plain_User) & any_of(..none)), 0);
    expect_equal(matching(db, (Users.age > 0) & any_of(..none)), 0);
    expect_equal(matching(db, (Users.id == 1) | any_of(..none)), 1);
    expect_equal(matching(db, not_of(any_of(..none))), 3);
    expect_equal(matching(db, (Users.id == 1) & all_of(..none)), 1);
} @test

contains_text_takes_the_text_as_it_is :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Titled :: struct @table(titled) { id: s64; @primary_key title: string; part: string; }
    create_table(db, Titled);
    TITLES :: string.["100% sure", "1000 ways", "a_b", "aXb", "back\\slash", "back/slash", "it's", "ÉCOLE", ""];
    for TITLES insert_id(db, Titled.{title = it, part = slice(it, 0, min(it.count, 4))});
    Columns: Orm_Columns(Titled);
    for string.["100%", "%", "_", "a_b", "\\", "\\s", "'", "A_B", "SURE", "É", "é", "", "%%", "\\%"] {
        part := it;
        expected := 0;
        for TITLES {
            lower := to_lower_copy(it,, temp);
            if !part || find_index_from_left(lower, to_lower_copy(part,, temp)) >= 0 expected += 1;
        }
        n, err := count_dynamic(db, Titled, contains_text(Columns.title, part));
        expect_equal(n, expected, tprint("%: %", part, err.message));
        n, err = count(db, Titled, #code contains_text(it.title, part) && it.id > 0);
        expect_equal(n, expected, tprint("%: %", part, err.message));
    }
    { n, e := count(db, Titled, #code contains_text(it.title, "0%")); expect_equal(n, 1, e.message); }
    { n, e := count(db, Titled, #code contains_text(it.title, it.part)); expect_equal(n, TITLES.count, e.message); }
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

// ---- Any JSON, and tables, in @json members ----

Limit :: struct @json(rename_all=camelCase) { max_count: int; mode: Side; }
Settings :: struct {
    extra: Orm_Json;
    limits: Table(string, Limit);
    sizes: [] [2] int;
    tags: Table(string, string);
}
Service :: struct @table(services) {
    id: s64; @primary_key
    settings: Settings; @json
    data: Orm_Json; @json
    maybe: Orm_Nullable(Orm_Json); @json
    labels: Table(string, int); @json
}

SERVICE_SQL :: #string END
insert into services(id, settings, data, maybe, labels) values
    (1, '{"extra":{"user":{"name":"Ada"},"size":12,"on":true},"limits":{"cpu":{"maxCount":4,"mode":"RIGHT"}},"sizes":[[1,2],[3,4]],"tags":{"the key":"x"}}',
        '{"a":[1,{"b":"deep"}],"n":1.50}', null, '{"z":1,"a":2}'),
    (2, '{"extra":null,"limits":{},"sizes":[],"tags":{}}', '"just text"', 'null', '{}');
END;

services_db :: () -> Sqlite_Db {
    db := memory_db();
    err := create_table(db, Service);
    assert(err.kind == .NONE, "%", err.message);
    err = exec(db, SERVICE_SQL);
    assert(err.kind == .NONE, "%", err.message);
    return db;
}

any_json_and_tables_are_read_copied_and_written :: (t: *Test) {
    db := services_db(); defer close(*db);
    service, found, err := find(db, Service, 1);
    expect(found, err.message);
    reset_temporary_storage();
    for 1..64 memset(talloc(4096), 0xaa, 4096);
    expect_equal(json_find(*service.settings.extra, "user.name").text, "Ada");
    expect_equal(json_find(*service.data, "n").text, "1.50");
    expect_equal(table_find_pointer(*service.settings.limits, "cpu").max_count, 4);
    expect_equal(table_find_pointer(*service.labels, "a").*, 2);
    expect(!service.maybe.has_value);

    expect_equal(json_put(*service.settings.extra, "user.city", "London"), "");
    expect(json_drop(*service.data, "a[0]"));
    table_set(*service.labels, copy_string("m"), 3);
    expect_equal(update(db, service).kind, Sqlite_Error_Kind.NONE);
    free_row(*service);
    expect_equal(raw_text(db, "select data from services where id = 1"), "{\"a\":[{\"b\":\"deep\"}],\"n\":1.50}");
    expect_equal(raw_text(db, "select labels from services where id = 1"), "{\"a\":2,\"m\":3,\"z\":1}");
    expect_equal(raw_text(db, "select settings ->> '$.extra.user.city' from services where id = 1"), "London");

    // A JSON null and no value at all are two things.
    second, found2 := find(db, Service, 2); defer free_row(*second);
    expect(found2 && second.maybe.has_value && second.maybe.value.kind == .NULL);
    expect_equal(second.data.text, "just text");

    rows, err2 := select(db, Service);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE, err2.message);
    expect_equal(rows.count, 2);
    stored, err3 := insert(db, Service.{data = rows[0].data, settings = rows[0].settings});
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE, err3.message);
    free_rows(rows);
    expect_equal(json_find(*stored.data, "a[0].b").text, "deep");
    free_row(*stored);

    each_err: Sqlite_Error;
    kept: Service;
    for each(db, Service, #code it.id == 1, error = *each_err) {
        json_put(*it.data, "n", 2);    // Borrowed, so in temporary storage.
        kept = copy_row(it);
    }
    expect_equal(json_to_string(kept.data), "{\"a\":[{\"b\":\"deep\"}],\"n\":2}");
    free_row(*kept);
} @test

filters_reach_into_any_json_tables_and_arrays :: (t: *Test) {
    expect_equal(filter_sql(Service, #code it.settings.extra.user.name == "Ada"), "((\"settings\" ->> '$.extra.user.name') = 'Ada')");
    expect_equal(filter_sql(Service, #code it.settings.limits["cpu"].max_count > 3), "((\"settings\" ->> '$.limits.cpu.maxCount') > 3)");
    expect_equal(filter_sql(Service, #code it.settings.limits["cpu"].mode == .RIGHT), "((\"settings\" ->> '$.limits.cpu.mode') = 'RIGHT')");
    expect_equal(filter_sql(Service, #code it.settings.tags["the key"] == "x"), "((\"settings\" ->> '$.tags.\"the key\"') = 'x')");
    expect_equal(filter_sql(Service, #code it.settings.sizes[1][0] == 3), "((\"settings\" ->> '$.sizes[1][0]') = 3)");
    expect_equal(filter_sql(Service, #code it.data.a[1]["b"] == null), "((\"data\" ->> '$.a[1].b') IS NULL)");

    db := services_db(); defer close(*db);
    matches_first :: (t: *Test, n: int, err: Sqlite_Error, loc := #caller_location) {
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message, loc = loc);
        expect_equal(n, 1, loc = loc);
    }
    size := 11;
    name := "Ada";
    right := Side.RIGHT;
    { n, e := count(db, Service, #code it.settings.extra.size > size && it.settings.extra.user.name == name); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.settings.extra.on == true); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.settings.limits["cpu"].max_count + 1 == 5 && it.settings.limits["cpu"].mode == right); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.settings.sizes[1][1] == 4); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.data.a[1].b == "deep"); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.labels["z"] == 1); matches_first(t, n, e); }
    { n, e := count(db, Service, #code it.settings.limits["gpu"].max_count == null && it.id == 1); matches_first(t, n, e); }
    { n, e := count(db, Service, #code in(it.settings.extra.size, int.[12, 13])); matches_first(t, n, e); }
    rows, err := select(db, Service, order_by = #code desc(it.settings.extra.size), limit = 1); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows[0].id, 1);
    best, err2 := select_value(db, Orm_Nullable(int), Service, #code max(it.labels["a"]));
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(best.value, 2);
} @test

// The names in a table follow its member's note, in what is stored and in filters.
Paint :: enum u8 { DARK_RED; PALE_BLUE; }
Paints :: struct @table(paints) {
    id: s64; @primary_key
    all: struct {
        kebab: Table(string, Paint);      @json(rename_all=kebab-case)
        numbers: Table(string, Paint);    @json(as_number)
        none: Orm_Json;                   @json(skip_serializing_if=null)
        empty: Table(string, int);        @json(skip_serializing_if=empty)
    }; @json
    data: Orm_Json; @json
    counts: Table(string, int); @json
    big: u64; @u64_bits
}

notes_on_tables_and_any_json :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Paints);
    paints: Paints;
    table_set(*paints.all.kebab, "a", .PALE_BLUE);
    table_set(*paints.all.numbers, "a", .PALE_BLUE);
    defer deinit(*paints.all.kebab);
    defer deinit(*paints.all.numbers);
    stored, err := insert(db, paints); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select \"all\" from paints"), "{\"kebab\":{\"a\":\"pale-blue\"},\"numbers\":{\"a\":1}}");
    expect_equal(table_find_pointer(*stored.all.kebab, "a").*, Paint.PALE_BLUE);
    expect_equal(table_find_pointer(*stored.all.numbers, "a").*, Paint.PALE_BLUE);
    pale := Paint.PALE_BLUE;
    { n, e := count(db, Paints, #code it.all.kebab["a"] == .PALE_BLUE && it.all.numbers["a"] == .PALE_BLUE); expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.all.kebab["a"] == pale && it.all.numbers["a"] == pale);             expect_equal(n, 1, e.message); }
} @test

any_json_and_tables_in_update_where_and_upsert :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Paints);
    insert_id(db, Paints.{});
    data := parse_json("{\"b\":1.50,\"a\":[null,\"x\"]}"); defer free_row(*data);
    counts: Table(string, int); defer deinit(*counts);
    table_set(*counts, "z", 1);
    table_set(*counts, "it's", 2);
    { n, e := update_where(db, Paints, #code { it.data = data; it.counts = counts; }, #code it.id == 1); expect_equal(n, 1, e.message); }
    expect_equal(raw_text(db, "select data || counts from paints"), "{\"b\":1.50,\"a\":[null,\"x\"]}{\"it's\":2,\"z\":1}");
    stored, err := upsert(db, Paints.{id = 1, data = make_json("s",, temp)}, #code it.id, set = #code { it.data = excluded(it.data); it.counts = counts; });
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(stored.data.text, "s");
    expect_equal(stored.counts.count, 2);
} @test

// What is in an Orm_Json has no type, so a filter takes what is compared with it as it is.
any_json_compares_with_what_it_is_given :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Paints);
    for string.["5", "{\"n\":5,\"s\":\"5\",\"on\":true}", "\"text\"", "{\"n\":-2.5,\"it's. [a]\":1}"] {
        e := exec(db, "insert into paints(\"all\", data, counts, big) values ('{}', ?, '{}', 0)", it);
        expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
    }
    five := 5;
    text := "5";
    yes := true;
    half: float64 = 2.5;
    { n, e := count(db, Paints, #code it.data.on == 1);                          expect_equal(n, 1, e.message); }    // `true` is 1, as SQLite has it.
    { n, e := count(db, Paints, #code it.data == five);                          expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data == "text");                        expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data.n == five);                        expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data.n == text);                        expect_equal(n, 0, e.message); }
    { n, e := count(db, Paints, #code it.data.s == text);                        expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data.on == yes);                        expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data.on);                               expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code abs(it.data.n) == 5); expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code abs(it.data.n) == half);                   expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data.n + half == 0);                    expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code coalesce(it.data.n, five) == 5);           expect_equal(n, 3, e.message); }
    { n, e := count(db, Paints, #code in(it.data.n, int.[4, 5]));                expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code it.data["it's. [a]"] == 1);                  expect_equal(n, 1, e.message); }
    { n, e := count(db, Paints, #code between(it.data.n, -3, five));             expect_equal(n, 2, e.message); }
} @test

Document :: struct @table(documents) { id: s64; @primary_key data: Orm_Json; @json limits: Table(string, int); @json }

// What the README says of them, line by line.
any_json_and_tables_as_the_readme_has_them :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Document);
    exec(db, "insert into documents values (1, ?, '{\"cpu\":4,\"cpu\":2}')", "{\"user\":{\"name\":\"Ada\"},\"tags\":[1.50],\"my key\":{\"size\":3},\"a\":1,\"a\":2}");
    document := find(db, Document, 1);
    defer free_row(*document);
    data := *document.data;
    name := json_find(data, "user.name");
    expect(name && name.text == "Ada");
    expect_equal(json_put(data, "user.city", "London"), "");
    expect_equal(json_find(data, "\"my key\".size").text, "3");
    expect_equal(json_find(data, "a").text, "1");
    keys: String_Builder;
    for data.items print_to_builder(*keys, "% ", it.key);
    expect_equal(builder_to_string(*keys,, temp), "user tags my key a a ");
    expect_equal(json_put(data, "tags[1]", Little.{7}), "");
    expect_equal(json_put(data, "tags[3]", 1), "json_put: the array at `tags` has only 2 items");
    expect_equal(json_put(data, "new.deep", data.*), "");
    expect(json_drop(data, "new"));
    expect_equal(json_to_string(data.*), "{\"user\":{\"name\":\"Ada\",\"city\":\"London\"},\"tags\":[1.50,{\"n\":7}],\"my key\":{\"size\":3},\"a\":1,\"a\":2}");
    little, problem := json_as(json_find(data, "tags[1]").*, Little);
    expect_equal(problem, "");
    expect_equal(little.n, 7);
    _, problem = json_as(json_find(data, "tags").*, Little);
    expect(problem != "");

    expect_equal(document.limits.count, 1);
    expect_equal(table_find_pointer(*document.limits, "cpu").*, 2);
    { n, e := count(db, Document, #code it.limits["cpu"] == 4 && it.data.a == 1 && it.data["my key"].size == 3 && it.data.none == null); expect_equal(n, 1, e.message); }
    table_set(*document.limits, copy_string("memory"), 512);
    update(db, document);
    expect_equal(raw_text(db, "select limits from documents"), "{\"cpu\":2,\"memory\":512}");

    made, problem2 := make_json("Ada"); defer free_row(*made);
    expect(!problem2 && made.kind == .STRING && made.text == "Ada");
    zero := 0.0;
    _, problem2 = make_json(1 / zero);
    expect(contains(problem2, "infinity"), problem2);
    _, problem2 = parse_json("{\"a\":}");
    expect(contains(problem2, "at byte 5"), problem2);
} @test

// ---- Whole @json columns, and what SQLite can't compare ----

Little :: struct { n: int; }
Wholes :: struct @table(wholes) {
    id: s64; @primary_key
    text: string; @json
    flag: bool; @json
    side: Side; @json
    small: Little; @json
    list: [] int; @json
    fixed: [3] int; @json
    count: u8; @json
    maybe: Orm_Nullable(Little); @json
    other: Little; @json
    ratio: float64; @json
}

wholes_db :: () -> Sqlite_Db {
    db := memory_db();
    err := create_table(db, Wholes);
    assert(err.kind == .NONE, "%", err.message);
    for string.["abc", "def", "5"] {
        _, e := insert_id(db, Wholes.{text = it, flag = it_index == 1, side = ifx it_index then Side.RIGHT else .LEFT, small = .{it_index}, fixed = .[1, 2, it_index], count = xx (it_index + 9)});
        assert(e.kind == .NONE, "%", e.message);
    }
    return db;
}

// They used to be bound as they were, so that "5" was stored as the number 5, and the row couldn't be read again.
update_where_stores_json_in_a_json_column :: (t: *Test) {
    db := wholes_db(); defer close(*db);
    expect_stored :: (t: *Test, db: Sqlite_Db, n: int, err: Sqlite_Error, column: string, wanted: string, loc := #caller_location) {
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message, loc = loc);
        expect_equal(n, 1, loc = loc);
        expect_equal(raw_text(db, tprint("select ifnull(%, 'NULL') from wholes where id = 1", column)), wanted, loc = loc);
        row, found, read := find(db, Wholes, 1); defer free_row(*row);
        expect(found, read.message, loc = loc);
    }
    five := "5";
    yes := true;
    right := Side.RIGHT;
    small := Little.{7};
    numbers := int.[4, 5];
    fixed: [3] int = .[7, 8, 9];
    byte: u8 = 200;
    none: Orm_Nullable(Little);
    { n, e := update_where(db, Wholes, #code it.text = five, #code it.id == 1);       expect_stored(t, db, n, e, "text", "\"5\""); }
    { n, e := update_where(db, Wholes, #code it.text = "it's", #code it.id == 1);     expect_stored(t, db, n, e, "text", "\"it's\""); }
    { n, e := update_where(db, Wholes, #code it.flag = yes, #code it.id == 1);        expect_stored(t, db, n, e, "flag", "true"); }
    { n, e := update_where(db, Wholes, #code it.flag = false, #code it.id == 1);      expect_stored(t, db, n, e, "flag", "false"); }
    { n, e := update_where(db, Wholes, #code it.side = right, #code it.id == 1);      expect_stored(t, db, n, e, "side", "\"RIGHT\""); }
    { n, e := update_where(db, Wholes, #code it.side = .LEFT, #code it.id == 1);      expect_stored(t, db, n, e, "side", "\"LEFT\""); }
    { n, e := update_where(db, Wholes, #code it.small = small, #code it.id == 1);     expect_stored(t, db, n, e, "small", "{\"n\":7}"); }
    { n, e := update_where(db, Wholes, #code it.list = numbers, #code it.id == 1);    expect_stored(t, db, n, e, "list", "[4,5]"); }
    { n, e := update_where(db, Wholes, #code it.fixed = fixed, #code it.id == 1);     expect_stored(t, db, n, e, "fixed", "[7,8,9]"); }
    { n, e := update_where(db, Wholes, #code it.count = byte, #code it.id == 1);      expect_stored(t, db, n, e, "count", "200"); }
    { n, e := update_where(db, Wholes, #code it.count = 5, #code it.id == 1);         expect_stored(t, db, n, e, "count", "5"); }
    { n, e := update_where(db, Wholes, #code it.ratio = -2, #code it.id == 1);        expect_stored(t, db, n, e, "ratio", "-2.0"); }
    { n, e := update_where(db, Wholes, #code it.maybe = small, #code it.id == 1);     expect_stored(t, db, n, e, "maybe", "{\"n\":7}"); }
    { n, e := update_where(db, Wholes, #code it.maybe = null, #code it.id == 1);      expect_stored(t, db, n, e, "maybe", "NULL"); }
    { n, e := update_where(db, Wholes, #code it.maybe = it.small, #code it.id == 1);  expect_stored(t, db, n, e, "maybe", "{\"n\":7}"); }
    { n, e := update_where(db, Wholes, #code it.maybe = none, #code it.id == 1);      expect_stored(t, db, n, e, "maybe", "NULL"); }
    { n, e := update_where(db, Wholes, #code { it.other = it.small; it.text = five; }, #code it.id == 1); expect_stored(t, db, n, e, "other", "{\"n\":7}"); }
    zero: float64 = 0;
    infinite := 1 / zero;
    n, e := update_where(db, Wholes, #code it.ratio = infinite, #code it.id == 1);
    expect_equal(e.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(raw_text(db, "select ratio from wholes where id = 1"), "-2.0");

    stored, e2 := upsert(db, Wholes.{id = 1, text = "new", small = .{1}}, #code it.id, set = #code { it.text = five; it.small = excluded(it.small); it.side = right; });
    defer free_row(*stored);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
    expect_equal(stored.text, "5");
    expect_equal(stored.small.n, 1);
    expect_equal(stored.side, Side.RIGHT);
} @test

// The text of the JSON isn't the value, so a comparison has to take it out.
a_whole_json_column_is_compared_by_its_value :: (t: *Test) {
    db := wholes_db(); defer close(*db);
    expect_equal(filter_sql(Wholes, #code it.text == "abc"), "((\"text\" ->> '$') = 'abc')");
    five := "5";
    yes := true;
    right := Side.RIGHT;
    numbers := u8.[9, 11];
    { n, e := count(db, Wholes, #code it.text == "abc");                  expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code it.text == five);                   expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code like(it.text, "%b%"));              expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code it.flag == yes);                    expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code it.flag && it.count > 5);           expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code it.side == .RIGHT);                 expect_equal(n, 2, e.message); }
    { n, e := count(db, Wholes, #code it.side == right);                  expect_equal(n, 2, e.message); }
    { n, e := count(db, Wholes, #code it.count + 1 > 10);                 expect_equal(n, 2, e.message); }
    { n, e := count(db, Wholes, #code in(it.count, numbers));             expect_equal(n, 2, e.message); }
    { n, e := count(db, Wholes, #code it.maybe == null);                  expect_equal(n, 3, e.message); }
    n, e := delete_where(db, Wholes, #code it.text != five);
    expect_equal(n, 2, e.message);
} @test

// What coalesce, min and max give is stored as the enum they are given is, by its name or by its number.
Dyes :: struct @table(dyes) {
    id: s64; @primary_key
    v: struct { name: Paint; kebab: Paint; @json(rename_all=kebab-case) number: Paint; @json(as_number)
                ok: bool; }; @json
    text: Orm_Nullable(Paint); @as_text
    other: Paint; @as_text
    plain: Paint;
}

enums_in_coalesce_min_and_max :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Dyes);
    insert_many(db, Dyes.[.{v = .{.PALE_BLUE, .PALE_BLUE, .PALE_BLUE, true}, text = some(Paint.PALE_BLUE), other = .PALE_BLUE, plain = .PALE_BLUE}, .{}]);
    red := Paint.DARK_RED;
    blue := Paint.PALE_BLUE;
    { n, e := count(db, Dyes, #code coalesce(it.v.name, red) == blue);          expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.v.kebab, red) == blue);         expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.v.number, red) == blue);        expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.text, blue) == blue);           expect_equal(n, 2, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.text, red) != blue);            expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.text, .DARK_RED) == .PALE_BLUE); expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.text, it.other) == blue);       expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.plain, red) == blue);           expect_equal(n, 1, e.message); }
    { n, e := count(db, Dyes, #code coalesce(it.text, it.text) == null);        expect_equal(n, 1, e.message); }
    { n, e := update_all(db, Dyes, #code it.other = coalesce(it.text, blue)); expect_equal(n, 2, e.message); }
    expect_equal(raw_text(db, "select group_concat(other) from dyes"), "PALE_BLUE,PALE_BLUE");
} @test

// A bool in JSON is a condition by itself, as any bool is.
a_json_bool_is_a_condition :: (t: *Test) {
    db := wholes_db(); defer close(*db);
    { n, e := count(db, Wholes, #code it.flag);           expect_equal(n, 1, e.message); }
    { n, e := count(db, Wholes, #code !it.flag);          expect_equal(n, 2, e.message); }
    { n, e := delete_where(db, Wholes, #code it.flag);    expect_equal(n, 1, e.message); }
} @test

dynamic_filters_refuse_a_json_column :: (t: *Test) {
    db := wholes_db(); defer close(*db);
    Columns: Orm_Columns(Wholes);
    rows, err := select_dynamic(db, Wholes, Columns.text == "abc"); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect(contains(err.message, "\"text\" is a @json column"), err.message);
    n, err2 := count_dynamic(db, Wholes, is_in(Columns.count, u8.[9]));
    expect_equal(err2.kind, Sqlite_Error_Kind.MISUSE);
    n, err2 = count_dynamic(db, Wholes, is_null(Columns.maybe));
    expect_equal(n, 3, err2.message);
    n, err2 = count_dynamic(db, Wholes, sql_condition(Wholes, "text ->> '$' = ?", "abc"));
    expect_equal(n, 1, err2.message);
} @test

Night_Mode :: enum u8 { LIGHT_MODE; DARK_MODE; }
Nights :: struct { mode: Night_Mode; @json(rename_all=kebab-case)
                   owner: Orm_Id(Org);
                   big: u64;
}
Nightly :: struct @table(nightly) {
    id: s64; @primary_key
    nights: Nights; @json
    named: Night_Mode; @as_text
}

filters_know_how_json_stores_enums_and_ids :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Nightly);
    insert_many(db, Nightly.[.{nights = .{.DARK_MODE, .{7}, 5}}, .{nights = .{.LIGHT_MODE, .{8}, 0xffff_ffff_ffff_ffff}}, .{nights = .{xx 9, .{9}, 1}}]);
    expect_equal(raw_text(db, "select nights from nightly where id = 1"), "{\"mode\":\"dark-mode\",\"owner\":{\"value\":7},\"big\":5}");
    expect_equal(filter_sql(Nightly, #code it.nights.mode == .DARK_MODE), "((\"nights\" ->> '$.mode') = 'dark-mode')");
    dark := Night_Mode.DARK_MODE;
    nameless := cast,no_check(Night_Mode) 9;
    owner := Orm_Id(Org).{8};
    five := 5;
    { n, e := count(db, Nightly, #code it.nights.mode == dark);       expect_equal(n, 1, e.message); }
    { n, e := count(db, Nightly, #code it.nights.mode == nameless);   expect_equal(n, 1, e.message); }
    { n, e := count(db, Nightly, #code it.nights.owner == owner);     expect_equal(n, 1, e.message); }
    { n, e := count(db, Nightly, #code it.nights.owner == 7);         expect_equal(n, 1, e.message); }
    // A u64 is fine with what SQLite has integers for, whatever is stored.
    { n, e := count(db, Nightly, #code it.nights.big > five);         expect_equal(n, 1, e.message); }
    SMALL :: 1 << 2;
    MOST :: 0x7fff_ffff_ffff_ffff;
    { n, e := count(db, Nightly, #code it.nights.big > SMALL);        expect_equal(n, 2, e.message); }
    { n, e := count(db, Nightly, #code it.nights.big > MOST);         expect_equal(n, 1, e.message); }
    { n, e := count(db, Nightly, #code it.nights.big > -SMALL);       expect_equal(n, 3, e.message); }
    { n, e := count(db, Nightly, #code it.nights.big <= 5);           expect_equal(n, 2, e.message); }
    { n, e := count(db, Nightly, #code it.nights.big > -5);           expect_equal(n, 3, e.message); }
    { n, e := count(db, Nightly, #code between(it.nights.big, -1, 4)); expect_equal(n, 1, e.message); }
} @test

Number_Or_Text :: union { a: int; b: string; }
five_in_a_union :: () -> Number_Or_Text { u: Number_Or_Text; u.a = 5;           return u; }

With_Union :: struct @table(with_union) {
    id: s64; @primary_key
    v: struct {
        x: int;
        name: string = "n"; @json(skip)
        u:    Number_Or_Text = #run five_in_a_union(); @json(skip)
        live: Number_Or_Text; @json(skip)
    }; @json
}

// Nothing says which member of a union is live, so what is in one is left alone. It used to be copied as if each were.
a_skipped_union_is_left_alone :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, With_Union);
    // What `union { a: int = 5; b: string; }` starts as may differ from compiler to compiler (round 14 gave 0). So what comes back from the ORM is
    // compared with a value that was never there.
    row: With_Union;
    expect_equal(row.v.u.a, 5, "before the ORM has seen it");
    row.v.x = 1;
    stored, err := insert(db, row);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(stored.v.u.a, 5);
    stored.v.live.b = "a literal";    // Copied or freed, it would be trouble.
    expect_equal(stored.v.name, "n");
    copy := copy_row(stored);
    free_row(*stored);
    expect_equal(copy.v.live.b, "a literal");
    expect_equal(copy.v.u.a, 5);
    free_row(*copy);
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

// A codec that keeps the text it's given, and parts of it, which is the obvious way to write one.
Url :: struct {
    text: string;
    host: string;
    parts: [..] string;    // The array is the codec's own, and the strings in it are parts of the text.
    nothing: string;
    SQL_TYPE :: "TEXT";
    sql_encode :: (u: Url) -> string { return u.text; }
    sql_decode :: (raw: string) -> Url {
        out: Url;
        out.text = raw;
        parts := split(raw, "/",, temp);
        out.host = parts[2];
        for parts array_add(*out.parts, it);
        out.nothing = slice(raw, raw.count, 0);
        return out;
    }
}
free_url :: (u: *Url) {
    free(u.text);
    free(u.host);
    for u.parts if it.count free(it);
    array_free(u.parts);
}
// One that makes its own, as they had to before.
Upper :: struct {
    text: string;
    SQL_TYPE :: "BLOB";
    sql_encode :: (u: Upper) -> [] u8 { return xx u.text; }
    sql_decode :: (raw: [] u8) -> Upper { return .{to_upper_copy(xx raw)}; }
}
Linked :: struct @table(linked) {
    id: s64; @primary_key
    url: Url;
    maybe: Orm_Nullable(Url);
    upper: Upper;
    title: string;
}

// They used to point into a row that SQLite had moved on from, and an update wrote that garbage back.
what_a_codec_keeps_of_its_text_outlives_the_row :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Linked);
    COUNT :: 50;
    for 1..COUNT {
        row: Linked;
        row.url.text = tprint("https://example.org/feed/%", it);
        if it & 1 { row.maybe.has_value = true; row.maybe.value.text = tprint("ftp://other%/x", it); }
        row.upper.text = tprint("up %", it);
        row.title = tprint("title %", it);
        insert_id(db, row);
    }
    check :: (t: *Test, row: *Linked, loc := #caller_location) {
        n := row.id;
        expect_equal(row.url.text, tprint("https://example.org/feed/%", n), loc = loc);
        expect_equal(row.url.host, "example.org", loc = loc);
        expect_equal(row.url.parts.count, 5, loc = loc);
        expect_equal(row.url.parts[4], tprint("%", n), loc = loc);
        expect_equal(row.maybe.has_value, n % 2 == 1, loc = loc);
        if row.maybe.has_value expect_equal(row.maybe.value.host, tprint("other%", n), loc = loc);
        expect_equal(row.upper.text, tprint("UP %", n), loc = loc);
        expect_equal(row.title, tprint("title %", n), loc = loc);
        free_url(*row.url);
        if row.maybe.has_value free_url(*row.maybe.value);
        free(row.upper.text);
    }
    rows, err := select(db, Linked, order_by = #code it.id);
    expect_equal(rows.count, COUNT, err.message);
    for * rows check(t, it);
    free_rows(rows);

    one, found := find(db, Linked, 7);
    expect(found);
    reused := fetch_value(db, string, "select 'something quite different, in the same place as before'"); defer free(reused);
    expect_equal(update(db, one).kind, Sqlite_Error_Kind.NONE);
    check(t, *one);
    free_row(*one);
    expect_equal(raw_text(db, "select url from linked where id = 7"), "https://example.org/feed/7");

    fetched, err2 := fetch(db, Linked, "select title, upper, maybe, url, id from linked order by id desc limit 3");
    expect_equal(fetched.count, 3, err2.message);
    for * fetched check(t, it);
    free_rows(fetched);

    urls, err3 := select_values(db, Url, Linked, #code it.url, order_by = #code it.id, limit = 3);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE, err3.message);
    for * urls { expect_equal(it.text, tprint("https://example.org/feed/%", it_index + 1)); free_url(it); }
    free_values(urls);
    url, err4 := fetch_value(db, Url, "select url from linked where id = 3");
    expect_equal(url.parts[4], "3", err4.message);
    free_url(*url);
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
