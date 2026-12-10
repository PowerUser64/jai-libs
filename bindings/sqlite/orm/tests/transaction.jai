// Stage 3: transaction blocks.

Row1 :: struct @table(row1) { id: s64; @primary_key n: int; }

row1_db :: () -> Sqlite_Db {
    db := memory_db();
    create_table(db, Row1);
    return db;
}

commits_at_the_end_of_the_body :: (t: *Test) {
    db := row1_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        expect(in_transaction(db));
        _, e := insert_id(db, Row1.{n = 1});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(!in_transaction(db));
    expect_equal(raw_int(db, "select count(*) from row1"), 1);
} @test

break_rolls_back :: (t: *Test) {
    db := row1_db(); defer close(*db);
    err: Sqlite_Error;
    for tx: transaction(db, *err) {
        _, e := insert_id(db, Row1.{n = 1});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        break;
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(!in_transaction(db));
    expect_equal(raw_int(db, "select count(*) from row1"), 0);
} @test

continue_ends_the_body_and_commits :: (t: *Test) {
    db := row1_db(); defer close(*db);
    err: Sqlite_Error;
    n := 0;
    for transaction(db, *err) {
        _, e := insert_id(db, Row1.{n = 1});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        n += 1;
        if n == 1 continue;
        _, never := insert_id(db, Row1.{n = 2});    // Never reached, and the body never runs twice.
        expect_equal(never.kind, Sqlite_Error_Kind.NONE);
    }
    expect_equal(n, 1);
    expect(!in_transaction(db));
    expect_equal(raw_int(db, "select count(*) from row1"), 1);
} @test

return_rolls_back :: (t: *Test) {
    db := row1_db(); defer close(*db);
    leave :: (db: Sqlite_Db) -> int {
        err: Sqlite_Error;
        for transaction(db, *err) {
            _, e := insert_id(db, Row1.{n = 1});
            expect_equal(e.kind, Sqlite_Error_Kind.NONE);
            return 7;
        }
        return 0;
    }
    expect_equal(leave(db), 7);
    expect(!in_transaction(db));
    expect_equal(raw_int(db, "select count(*) from row1"), 0);
} @test

a_reason_set_in_the_body_survives :: (t: *Test) {
    db := row1_db(); defer close(*db);
    exec(db, "create unique index one_n on row1(n)");
    err: Sqlite_Error;
    for transaction(db, *err) {
        _, first := insert_id(db, Row1.{n = 1});
        expect_equal(first.kind, Sqlite_Error_Kind.NONE);
        _, e := insert_id(db, Row1.{n = 1});
        if e.kind {
            err = e;
            break;
        }
    }
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from row1"), 0);
} @test

nested_inner_break_keeps_the_outer :: (t: *Test) {
    db := row1_db(); defer close(*db);
    err, inner_err: Sqlite_Error;
    for transaction(db, *err) {
        _, e := insert_id(db, Row1.{n = 1});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        for transaction(db, *inner_err) {
            _, e := insert_id(db, Row1.{n = 2});
            expect_equal(e.kind, Sqlite_Error_Kind.NONE);
            expect_equal(raw_int(db, "select count(*) from row1"), 2);
            break;
        }
        expect_equal(inner_err.kind, Sqlite_Error_Kind.NONE);
        expect(in_transaction(db));
        expect_equal(raw_int(db, "select count(*) from row1"), 1);
        for transaction(db, *inner_err) {
            _, e := insert_id(db, Row1.{n = 3});
            expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        }
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(!in_transaction(db));
    expect_equal(raw_text(db, "select group_concat(n) from (select n from row1 order by n)"), "1,3");
} @test

an_outer_break_undoes_a_committed_inner :: (t: *Test) {
    db := row1_db(); defer close(*db);
    err, inner_err: Sqlite_Error;
    for transaction(db, *err) {
        for transaction(db, *inner_err) {
            _, e := insert_id(db, Row1.{n = 1});
            expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        }
        break;
    }
    expect_equal(raw_int(db, "select count(*) from row1"), 0);
} @test

immediate_mode_takes_the_lock_now :: (t: *Test) {
    path := test_file(t, "immediate.db");
    defer remove_test_file(path);
    a := open_sqlite(path); defer close(*a);
    b := open_sqlite(path); defer close(*b);
    create_table(a, Row1);
    err, err2: Sqlite_Error;
    ran := false;
    for transaction(a, *err, mode = .IMMEDIATE) {
        for transaction(b, *err2, mode = .IMMEDIATE) ran = true;
        expect(!ran);
        expect_equal(err2.kind, Sqlite_Error_Kind.BUSY);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
} @test

busy_at_commit_is_reported_and_rolled_back :: (t: *Test) {
    path := test_file(t, "busy.db");
    defer remove_test_file(path);
    writer := open_sqlite(path); defer close(*writer);
    reader := open_sqlite(path); defer close(*reader);
    create_table(writer, Row1);
    insert_id(writer, Row1.{n = 1});

    // A reader holding a shared lock stops a rollback-journal commit.
    q := prepare(reader, "select * from row1");
    defer close(*q);
    step(q);

    err: Sqlite_Error;
    for transaction(writer, *err) {
        _, e := insert_id(writer, Row1.{n = 2});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.BUSY);
    expect(!in_transaction(writer));
    reset(q);
    expect_equal(raw_int(writer, "select count(*) from row1"), 1);
} @test

a_failed_begin_skips_the_body :: (t: *Test) {
    db := row1_db();
    close(*db);
    err: Sqlite_Error;
    ran := false;
    for transaction(db, *err) ran = true;
    expect(!ran);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
} @test
