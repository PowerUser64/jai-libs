// Stage 2: typed reads and writes, checked against raw SQL.

Thing :: struct @table(things) {
    id: s64; @primary_key
    name: string; @unique
    n: int = 1;
    created: s64; @db_default(unixepoch())
    tag: Orm_Nullable(string);
}

Tag_Key :: struct { code: string; @primary_key n: int; }
Pair :: struct @primary_key(a,b) { a: s64; b: s64; note: string; }

things_db :: () -> Sqlite_Db {
    db := memory_db();
    assert(create_table(db, Thing).kind == .NONE);
    return db;
}

insert_assigns_keys_and_reads_defaults_back :: (t: *Test) {
    db := things_db(); defer close(*db);
    a, err := insert(db, Thing.{name = "a"}); defer free_row(*a);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(a.id, 1);
    b := insert(db, Thing.{name = "b"}); defer free_row(*b);
    expect_equal(b.id, 2);
    c := insert(db, Thing.{id = 50, name = "c"}); defer free_row(*c);
    expect_equal(c.id, 50);

    // The default came back, and the raw row agrees.
    expect(a.created > 1000000000);
    expect_equal(raw_int(db, "select created from things where id = 1"), a.created);
    expect_equal(a.n, 1);
    expect_equal(raw_int(db, "select count(*) from things where tag is null"), 3);
    // The value is copied, not borrowed from the input.
    input := "source";
    d := insert(db, Thing.{name = input}); defer free_row(*d);
    expect(d.name.data != input.data);
    expect_equal(d.name, "source");
} @test

insert_id_returns_the_key_and_allocates_nothing :: (t: *Test) {
    db := things_db(); defer close(*db);
    id, err := insert_id(db, Thing.{name = "a"});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(id.value, 1);
    id2 := insert_id(db, Thing.{id = 9, name = "b"});
    expect_equal(id2.value, 9);
    expect_equal(raw_text(db, "select name from things where id = 9"), "b");
} @test

unique_violation_is_a_value :: (t: *Test) {
    db := things_db(); defer close(*db);
    a := insert_id(db, Thing.{name = "a"});
    row, err := insert(db, Thing.{name = "a"});
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_UNIQUE);
    expect(contains(err.message, "UNIQUE constraint failed: things.name"), err.message);
    expect(contains(err.message, "INSERT INTO \"things\""), err.message);    // Names the SQL.
    expect_equal(row.id, 0);
    expect_equal(raw_int(db, "select count(*) from things"), 1);

    _, err2 := insert_id(db, Thing.{name = "a"});
    expect_equal(err2.code, cast(s32) C.CONSTRAINT_UNIQUE);
} @test

closed_connection_is_a_value :: (t: *Test) {
    db := things_db();
    close(*db);
    _, err := insert(db, Thing.{name = "a"});
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    _, found, err2 := find(db, Thing, 1);
    expect(!found);
    expect_equal(err2.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(update(db, Thing.{id = 1}).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(delete(db, Thing.{id = 1}).kind, Sqlite_Error_Kind.MISUSE);
} @test

find_says_found_or_not :: (t: *Test) {
    db := things_db(); defer close(*db);
    exec(db, "insert into things(id, name, n, created, tag) values (7, 'seven', 3, 123, 'T')");
    row, found, err := find(db, Thing, 7); defer free_row(*row);
    expect(found);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(row.name, "seven");
    expect_equal(row.n, 3);
    expect_equal(row.created, 123);
    expect(row.tag.has_value);
    expect_equal(row.tag.value, "T");

    none, found2, err2 := find(db, Thing, 8);
    expect(!found2);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);    // Not an error.
    expect_equal(none.name, "");
} @test

find_through_an_id :: (t: *Test) {
    db := people_db(); defer close(*db);
    person, _, err := find(db, Person, 1); defer free_row(*person);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(person.org.has_value);
    org, found, err2 := find(db, person.org.value); defer free_row(*org);
    expect(found);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(org.name, "Acme");
    expect(person.org.value == id_of(org));
    missing: Orm_Id(Org);
    missing.value = 99;
    _, found3 := find(db, missing);
    expect(!found3);
} @test

text_keys_and_composite_keys :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Tag_Key);
    create_table(db, Pair);
    stored, err := insert(db, Tag_Key.{code = "abc", n = 1}); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.code, "abc");
    row, found := find(db, Tag_Key, "abc"); defer free_row(*row);
    expect(found);
    expect_equal(row.n, 1);
    row.n = 2;
    expect_equal(update(db, row).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select n from Tag_Key where code = 'abc'"), 2);

    insert_many(db, Pair.[.{a = 1, b = 1, note = "x"}, .{a = 1, b = 2, note = "y"}, .{a = 2, b = 1, note = "z"}]);
    expect_equal(raw_int(db, "select count(*) from Pair"), 3);
    expect_equal(update(db, Pair.{a = 1, b = 2, note = "changed"}).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select note from Pair where a = 1 and b = 2"), "changed");
    expect_equal(raw_text(db, "select note from Pair where a = 1 and b = 1"), "x");
    expect_equal(delete(db, Pair.{a = 1, b = 1}).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from Pair"), 2);
    p, found2 := find_where(db, Pair, #code it.a == 2 && it.b == 1); defer free_row(*p);
    expect(found2);
    expect_equal(p.note, "z");
} @test

update_writes_every_column_by_key_and_keeps_db_defaults :: (t: *Test) {
    db := things_db(); defer close(*db);
    exec(db, "insert into things(id, name, n, created, tag) values (1, 'a', 1, 111, null), (2, 'b', 2, 222, 'keep')");
    err := update(db, Thing.{id = 1, name = "z", n = 9, tag = some("new")});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(changes(db), 1);
    expect_equal(raw_text(db, "select name from things where id = 1"), "z");
    expect_equal(raw_int(db, "select n from things where id = 1"), 9);
    expect_equal(raw_text(db, "select tag from things where id = 1"), "new");
    expect_equal(raw_int(db, "select created from things where id = 1"), 111);    // @db_default isn't written.
    expect_equal(raw_text(db, "select name from things where id = 2"), "b");       // The other row is untouched.

    err = update(db, Thing.{id = 99, name = "ghost"});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(changes(db), 0);

    // An empty Orm_Nullable writes NULL.
    update(db, Thing.{id = 2, name = "b", n = 2});
    expect_equal(raw_int(db, "select tag is null from things where id = 2"), 1);
} @test

delete_by_value_and_by_id :: (t: *Test) {
    db := things_db(); defer close(*db);
    exec(db, "insert into things(id, name, n) values (1, 'a', 1), (2, 'b', 1), (3, 'c', 1)");
    expect_equal(delete(db, Thing.{id = 1}).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from things where id = 1"), 0);
    expect_equal(delete_by_id(db, Thing, 2).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from things"), 1);
    expect_equal(delete_by_id(db, Thing, 99).kind, Sqlite_Error_Kind.NONE);
    expect_equal(changes(db), 0);
} @test

insert_many_is_all_or_nothing :: (t: *Test) {
    db := things_db(); defer close(*db);
    rows := Thing.[.{name = "a"}, .{name = "b"}];
    expect_equal(insert_many(db, rows).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from things"), 2);
    expect(!in_transaction(db));

    bad := Thing.[.{name = "c"}, .{name = "a"}];
    err := insert_many(db, bad);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from things"), 2);
    expect(!in_transaction(db));

    // Inside a transaction, it undoes only its own rows.
    begin_err := exec(db, "BEGIN");
    expect_equal(begin_err.kind, Sqlite_Error_Kind.NONE);
    exec(db, "insert into things(name, n) values ('kept', 1)");
    err = insert_many(db, bad);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(in_transaction(db));
    exec(db, "COMMIT");
    expect_equal(raw_int(db, "select count(*) from things where name = 'kept'"), 1);
    expect_equal(raw_int(db, "select count(*) from things where name = 'c'"), 0);
} @test

upsert_updates_on_conflict :: (t: *Test) {
    db := things_db(); defer close(*db);
    exec(db, "insert into things(id, name, n, created) values (5, 'a', 1, 111)");
    stored, err := upsert(db, Thing.{name = "a", n = 7}, #code it.name); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.id, 5);          // Kept.
    expect_equal(stored.n, 7);           // Updated.
    expect_equal(stored.created, 111);   // @db_default isn't written.
    expect_equal(raw_int(db, "select count(*) from things"), 1);

    fresh := upsert(db, Thing.{name = "b", n = 2}, #code it.name); defer free_row(*fresh);
    expect_equal(fresh.id, 6);
    expect_equal(raw_int(db, "select count(*) from things"), 2);

    // A custom update: count hits.
    one := upsert(db, Thing.{name = "a", n = 100}, #code it.name, set = #code it.n += 1); defer free_row(*one);
    expect_equal(one.n, 8);
    two := upsert(db, Thing.{name = "a", n = 100}, #code it.name, set = #code it.n = excluded(it.n) + it.n); defer free_row(*two);
    expect_equal(two.n, 108);
    step_by := 2;
    three := upsert(db, Thing.{name = "a"}, #code it.name, set = #code it.n += step_by); defer free_row(*three);
    expect_equal(three.n, 110);
} @test

upsert_with_nothing_else_to_change_gets_or_creates :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Word :: struct @table(words) { id: s64; @primary_key text: string; @unique }
    create_table(db, Word);
    first, err := upsert(db, Word.{text = "hello"}, #code it.text); defer free_row(*first);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(first.id, 1);
    again, err2 := upsert(db, Word.{text = "hello"}, #code it.text); defer free_row(*again);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(again.id, 1);
    expect_equal(again.text, "hello");
    expect_equal(raw_int(db, "select count(*) from words"), 1);
} @test

composite_conflict_targets :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Pair);
    first := upsert(db, Pair.{a = 1, b = 2, note = "x"}, #code .[it.a, it.b]); defer free_row(*first);
    stored, err := upsert(db, Pair.{a = 1, b = 2, note = "y"}, #code .[it.a, it.b]); defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.note, "y");
    expect_equal(raw_int(db, "select count(*) from Pair"), 1);
} @test

raw_model_reader_needs_the_model_order :: (t: *Test) {
    db := things_db(); defer close(*db);
    exec(db, "insert into things(id, name, n, created) values (5, 'a', 1, 111)");
    q := prepare(db, tprint("select % from things", column_list(Thing)));
    defer close(*q);
    for row: rows(*q) {
        out: Thing;
        expect_equal(read_model(row, *out).kind, Sqlite_Error_Kind.NONE);
        expect_equal(out.name, "a");
        expect_equal(out.created, 111);
    }
} @test
