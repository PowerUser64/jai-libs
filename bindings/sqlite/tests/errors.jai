// Everything that should fail must fail with the right code and message, and leave things usable.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sqlite";

syntax_errors_say_where :: (t: *Test) {
    db := memory_db(); defer close(*db);
    err := exec(db, "selekt 1");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(err.code, cast(s32) 1);
    expect_equal(err.message, "near \"selekt\": syntax error");

    _, prepared := prepare(db, "select 1 from");
    expect_equal(prepared.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(prepared.message, "incomplete input");

    s, offset := prepare(db, "select nope_column");
    close(*s);
    expect_equal(offset.message, "no such column: nope_column");
    expect_equal(offset.offset, cast(s32) 7);

    // The connection carries on.
    expect_equal(query_value(db, int, "select 1"), 1);
    expect_equal(exec(db, "select 1").kind, Sqlite_Error_Kind.NONE);
} @test

empty_sql_is_reported :: (t: *Test) {
    db := memory_db(); defer close(*db);
    s, err := prepare(db, "-- nothing here");
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect(s.handle == null);
    // A multi-statement exec with nothing in it is fine, as in C.
    expect_equal(exec(db, "").kind, Sqlite_Error_Kind.NONE);
    has_row, step_err := step(s);
    expect(!has_row);
    expect_equal(step_err.kind, Sqlite_Error_Kind.MISUSE);
} @test

constraints_have_extended_codes :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table u(id integer primary key, name text unique not null, n int check (n > 0))");
    expect_equal(exec(db, "insert into u values (1, 'a', 1)").kind, Sqlite_Error_Kind.NONE);

    err := exec(db, "insert into u values (2, 'a', 1)");
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_UNIQUE);
    expect_equal(err.message, "UNIQUE constraint failed: u.name");

    err = exec(db, "insert into u values (1, 'b', 1)");
    expect_equal(err.code, cast(s32) C.CONSTRAINT_PRIMARYKEY);

    // Through a prepared statement as well.
    q := prepare(db, "insert into u values (?, ?, ?)");
    defer close(*q);
    err = exec(q, 3, SQL_NULL, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_NOTNULL);
    expect_equal(err.message, "NOT NULL constraint failed: u.name");

    err = exec(q, 3, "c", -1);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_CHECK);

    // The statement was left ready, and only the good insert lands.
    expect_equal(exec(q, 3, "c", 1).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(db, int, "select count(*) from u"), 2);
} @test

bad_parameters_are_reported :: (t: *Test) {
    db := memory_db(); defer close(*db);
    q := prepare(db, "select ?");
    defer close(*q);

    err := bind(q, 2, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.RANGE);
    expect_equal(err.message, "column index out of range");
    expect_equal(bind(q, 0, 1).kind, Sqlite_Error_Kind.RANGE);
    expect_equal(bind(q, 2, "text").kind, Sqlite_Error_Kind.RANGE);
    expect_equal(bind_all(q, 1, 2).kind, Sqlite_Error_Kind.RANGE);
    // Too few would otherwise leave the rest NULL without a word.
    two := prepare(db, "select ?, ?");
    defer close(*two);
    expect_equal(bind_all(two, 1).kind, Sqlite_Error_Kind.RANGE);
    expect_equal(bind_all(two, 1).message, "this statement has 2 parameters, but got 1 values");
    expect_equal(bind_all(two, 1, 2).kind, Sqlite_Error_Kind.NONE);

    named := bind(q, ":nope", 1);
    expect_equal(named.kind, Sqlite_Error_Kind.RANGE);
    expect_equal(named.message, "no parameter named :nope");

    Unsupported :: struct { x: int; }
    bad_type := bind_all(q, Unsupported.{1});
    expect_equal(bad_type.kind, Sqlite_Error_Kind.MISMATCH);
    ints := s32.[1, 2];
    expect_equal(bind_all(q, ints).kind, Sqlite_Error_Kind.MISMATCH);
    p := *ints;
    expect_equal(bind_all(q, p).kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(exec(db, "select ?", ints).kind, Sqlite_Error_Kind.MISMATCH);

    expect_equal(exec(q, 1, 2).kind, Sqlite_Error_Kind.RANGE);
} @test

one_statement_calls_refuse_more :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table t(a)");
    err := exec(db, "insert into t values (?); delete from t", 1);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect(contains(err.message, "one SQL statement"));
    expect_equal(query_value(db, int, "select count(*) from t"), 0);

    bad := exec(db, "insert into t values (?); nonsense", 1);
    expect_equal(bad.kind, Sqlite_Error_Kind.ERROR);

    // Trailing semicolons, spaces and comments are not statements.
    expect_equal(exec(db, "insert into t values (?); -- done\n  ; ", 1).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(db, int, "select count(*) from t ; "), 1);
} @test

no_rows_is_reported :: (t: *Test) {
    db := memory_db(); defer close(*db);
    value, err := query_value(db, int, "select 1 where 0");
    expect_equal(value, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.DONE);
    expect_equal(err.message, "the query returned no rows");

    text, bad := query_value(db, string, "selekt",, temp);
    expect_equal(text, "");
    expect_equal(bad.kind, Sqlite_Error_Kind.ERROR);
} @test

closed_things_are_reported :: (t: *Test) {
    db := memory_db();
    q := prepare(db, "select 1");
    close(*q);
    close(*q);
    expect(q.handle == null);
    expect_equal(exec(q).kind, Sqlite_Error_Kind.MISUSE);

    close(*db);
    close(*db);
    expect(db.handle == null);
    expect_equal(exec(db, "select 1").kind, Sqlite_Error_Kind.MISUSE);
    _, err := prepare(db, "select 1");
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    _, query_err := query_value(db, int, "select 1");
    expect_equal(query_err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(create_function(db, "f", () -> int { return 1; }).kind, Sqlite_Error_Kind.MISUSE);

    bound: Sqlite_Stmt;
    expect_equal(bind(bound, 1, 1).kind, Sqlite_Error_Kind.MISUSE);

    // The rest neither crash nor invent anything.
    expect_equal(changes(db), 0);
    expect_equal(total_changes(db), 0);
    expect_equal(last_insert_rowid(db), 0);
    interrupt(db);
    expect_equal(column(bound, 0, int), 0);
    expect_equal(column_count(bound), 0);
    has_row, step_err := step(bound);
    expect(!has_row);
    expect_equal(step_err.kind, Sqlite_Error_Kind.MISUSE);
} @test

statement_outliving_its_connection_is_safe :: (t: *Test) {
    db := memory_db();
    q := prepare(db, "select 40 + 2");
    close(*db);
    // SQLite keeps the connection until the last statement goes.
    has_row := step(q);
    expect(has_row);
    expect_equal(column(q, 0, int), 42);
    close(*q);
} @test

transactions_commit_and_roll_back :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table t(a)");
    count :: (db: Sqlite_Db) -> int { return query_value(db, int, "select count(*) from t"); }

    {
        tx, err := begin(db);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE);
        defer rollback(*tx);
        expect(in_transaction(db));
        exec(db, "insert into t values (1)");
        expect_equal(commit(*tx).kind, Sqlite_Error_Kind.NONE);
        expect(!tx.open);
        // Now the deferred rollback does nothing.
    }
    expect(!in_transaction(db));
    expect_equal(count(db), 1);

    {
        tx := begin(db, .IMMEDIATE);
        defer rollback(*tx);
        exec(db, "insert into t values (2)");
        expect_equal(count(db), 2);
        // Leaving the scope without committing undoes the insert.
    }
    expect(!in_transaction(db));
    expect_equal(count(db), 1);

    tx := begin(db, .EXCLUSIVE);
    _, nested := begin(db);
    expect_equal(nested.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(nested.message, "cannot start a transaction within a transaction");
    expect_equal(rollback(*tx).kind, Sqlite_Error_Kind.NONE);
    expect_equal(rollback(*tx).kind, Sqlite_Error_Kind.NONE);
    expect_equal(commit(*tx).kind, Sqlite_Error_Kind.MISUSE);
} @test

rollback_after_sqlite_already_rolled_back :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table t(a unique)");
    exec(db, "insert into t values (1)");
    tx := begin(db);
    defer rollback(*tx);
    // ON CONFLICT ROLLBACK ends the transaction from inside SQLite.
    err := exec(db, "insert or rollback into t values (1)");
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(!in_transaction(db));
    expect_equal(rollback(*tx).kind, Sqlite_Error_Kind.NONE);
} @test

savepoints_nest :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table t(a)");
    expect_equal(savepoint(db, "outer").kind, Sqlite_Error_Kind.NONE);
    exec(db, "insert into t values (1)");
    expect_equal(savepoint(db, "an \"odd\" name").kind, Sqlite_Error_Kind.NONE);
    exec(db, "insert into t values (2)");
    expect_equal(rollback_to_savepoint(db, "an \"odd\" name").kind, Sqlite_Error_Kind.NONE);
    expect_equal(release_savepoint(db, "an \"odd\" name").kind, Sqlite_Error_Kind.NONE);
    expect_equal(release_savepoint(db, "outer").kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(db, int, "select sum(a) from t"), 1);

    err := release_savepoint(db, "never made");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "no such savepoint"));
} @test
