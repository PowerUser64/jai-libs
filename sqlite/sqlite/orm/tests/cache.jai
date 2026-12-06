// Stage 6: the statement cache.

Row2 :: struct @table(row2) { id: s64; @primary_key n: int; }

cached_db :: (capacity := 8) -> Orm_Database {
    d, err := open_database(":memory:", cache_capacity = capacity);
    assert(err.kind == .NONE);
    create_table(d, Row2);
    exec(d, "insert into row2(id, n) values (1, 10), (2, 20), (3, 30)");
    return d;
}

repeating_a_call_prepares_once :: (t: *Test) {
    d := cached_db(); defer close(*d);
    wanted := 15;
    before := d.cache.prepares;
    for 1..1000 {
        n, err := count(d, Row2, #code it.n > wanted);
        if n != 2 || err.kind { expect(false, "wrong count"); break; }
    }
    expect_equal(d.cache.prepares - before, 1);
    expect_equal(d.cache.hits, 999);
} @test

a_plain_db_copied_from_a_database_skips_the_cache :: (t: *Test) {
    d := cached_db(); defer close(*d);
    before := d.cache.prepares;
    expect_equal(count(d.db, Row2), 3);
    expect_equal(d.cache.prepares, before);
} @test

nested_identical_loops_get_their_own_statements :: (t: *Test) {
    d := cached_db(); defer close(*d);
    err, inner_err: Sqlite_Error;
    pairs := 0;
    for a: each(d, Row2, order_by = #code it.id, error = *err) {
        // Same SQL text: a shared statement would restart the outer loop.
        for b: each(d, Row2, order_by = #code it.id, error = *inner_err) pairs += 1;
        expect_equal(a.id, it_index + 1);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(inner_err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(pairs, 9);
    expect_equal(raw_int(d, "select count(*) from row2"), 3);
} @test

eviction_finalizes_the_oldest :: (t: *Test) {
    d := cached_db(capacity = 2); defer close(*d);
    a := count(d, Row2, #code it.n > 1);
    b := count(d, Row2, #code it.n > 2);
    expect_equal(d.cache.used, 2);
    before := d.cache.prepares;
    c := count(d, Row2, #code it.n > 3);    // Evicts the first.
    expect_equal(d.cache.evictions, 1);
    expect_equal(d.cache.used, 2);
    expect_equal(d.cache.prepares, before + 1);
    b2 := count(d, Row2, #code it.n > 2);   // Still there.
    expect_equal(d.cache.prepares, before + 1);
    a2 := count(d, Row2, #code it.n > 1);   // Gone, so compiled again.
    expect_equal(d.cache.prepares, before + 2);
    expect_equal(a2, 3);
    // Only the entries are left, and each is really a live statement.
    live := 0;
    s := C.next_stmt(d.handle, null);
    while s {
        live += 1;
        s = C.next_stmt(d.handle, s);
    }
    expect_equal(live, 2);
} @test

closing_finalizes_everything :: (t: *Test) {
    d := cached_db();
    count(d, Row2);
    count(d, Row2, #code it.n > 1);
    plain := d.db;
    expect(C.next_stmt(plain.handle, null) != null);
    clear_statement_cache(d);
    expect(C.next_stmt(plain.handle, null) == null);
    expect_equal(d.cache.used, 0);
    expect_equal(count(d, Row2), 3);    // Still usable after a clear.
    close(*d);
    close(*d);
} @test

a_cached_statement_sees_schema_changes :: (t: *Test) {
    d := cached_db(); defer close(*d);
    wanted := 15;
    rows := select(d, Row2, #code it.n > wanted); defer free_rows(rows);
    expect_equal(rows.count, 2);
    prepares := d.cache.prepares;
    hits := d.cache.hits;

    // Another column: the same statement still works, with SQLite recompiling it behind the scenes.
    expect_equal(exec(d, "alter table row2 add column extra text").kind, Sqlite_Error_Kind.NONE);
    again := select(d, Row2, #code it.n > wanted); defer free_rows(again);
    expect_equal(again.count, 2);
    expect_equal(d.cache.prepares, prepares);
    expect_equal(d.cache.hits, hits + 1);

    // Its column changes meaning: dropped and put back as text.
    expect_equal(exec(d, "alter table row2 drop column n; alter table row2 add column n text").kind, Sqlite_Error_Kind.NONE);
    exec(d, "update row2 set n = 'twenty'");
    wrong, err := select(d, Row2, #code it.n > wanted);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(err.message, "row2.n: the value is TEXT, but the member needs an integer");
    expect_equal(wrong.count, 0);

    // A column it needs is gone: an error naming it, and the connection carries on.
    expect_equal(exec(d, "alter table row2 drop column n").kind, Sqlite_Error_Kind.NONE);
    gone, err2 := select(d, Row2, #code it.n > wanted);
    expect_equal(err2.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err2.message, "no such column: \"n\""), err2.message);
    expect_equal(gone.count, 0);
    expect_equal(exec(d, "alter table row2 add column n integer not null default 99").kind, Sqlite_Error_Kind.NONE);
    back := select(d, Row2, #code it.n > wanted); defer free_rows(back);
    expect_equal(back.count, 3);
} @test

a_table_dropped_and_recreated_is_found :: (t: *Test) {
    d := cached_db(); defer close(*d);
    expect_equal(count(d, Row2), 3);
    expect_equal(exec(d, "drop table row2").kind, Sqlite_Error_Kind.NONE);
    _, err := count(d, Row2);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    create_table(d, Row2);
    expect_equal(count(d, Row2), 0);
} @test

a_failed_prepare_is_not_cached :: (t: *Test) {
    d, _ := open_database(":memory:"); defer close(*d);
    _, err := count(d, Row2);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(d.cache.used, 0);
    create_table(d, Row2);
    n, err2 := count(d, Row2);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 0);
    expect_equal(d.cache.used, 1);
} @test

a_finished_loop_does_not_block_a_drop :: (t: *Test) {
    d := cached_db(); defer close(*d);
    err: Sqlite_Error;
    for each(d, Row2, error = *err) { }
    expect_equal(exec(d, "drop table row2").kind, Sqlite_Error_Kind.NONE);
    d2 := cached_db(); defer close(*d2);
    for each(d2, Row2, error = *err) break;
    expect_equal(exec(d2, "drop table row2").kind, Sqlite_Error_Kind.NONE);
} @test

bindings_do_not_leak_between_uses :: (t: *Test) {
    d := cached_db(); defer close(*d);
    s, err := prepare(d, "select ?");
    close(*s);
    wanted := 15;
    n := count(d, Row2, #code it.n > wanted);
    expect_equal(n, 2);
    wanted = 25;
    n = count(d, Row2, #code it.n > wanted);
    expect_equal(n, 1);
} @test

the_cache_works_through_every_call :: (t: *Test) {
    d := cached_db(capacity = 32); defer close(*d);
    for 1..2 {
        id := insert_id(d, Row2.{n = 1});
        stored, _ := insert(d, Row2.{n = 2});
        row, found := find(d, Row2, id.value);
        expect(found);
        update(d, row);
        delete(d, row);
        rows := fetch(d, Row2, "select id, n from row2 where id = ?", stored.id);
        free_rows(rows);
        update_where(d, Row2, #code it.n = 3, #code it.id == stored.id);
        delete_where(d, Row2, #code it.id == stored.id);
        upsert(d, Row2.{id = 9, n = 1}, #code it.id);
        delete_by_id(d, Row2, 9);
    }
    // Ten calls the second time round, and delete_by_id shares its text with delete the first time.
    expect_equal(d.cache.hits, 11);
    expect_equal(raw_int(d, "select count(*) from row2"), 3);
} @test

file_databases_can_use_wal :: (t: *Test) {
    path := test_file(t, "wal.db");
    defer remove_test_file(path);
    d, err := open_database(path, wal = true); defer close(*d);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(d, string, "pragma journal_mode",, temp), "wal");
} @test

opening_nothing_is_an_error_value :: (t: *Test) {
    d, err := open_database("/nonexistent/folder/x.db");
    expect_equal(err.kind, Sqlite_Error_Kind.CANTOPEN);
    expect(d.handle == null);
    close(*d);
} @test
