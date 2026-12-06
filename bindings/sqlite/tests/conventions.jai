// The conventions: the raw module, names that can't clash, cleanup, zero values, errors.

// A plain import costs a program none of these names.
Db :: struct { mine: int; }
Stmt :: struct { mine: int; }
Transaction :: struct { mine: int; }
Column_Type :: struct { mine: int; }
Open_Flags :: struct { mine: int; }
Function_Call :: struct { mine: int; }
Blob_Stream :: struct { mine: int; }
open :: (path: string, mode: int) -> int { return mode; }
finalize :: (x: int) -> int { return x; }
version :: () -> int { return 1; }

plain_names_are_free_for_the_program :: (t: *Test) {
    d: Db;
    expect_equal(d.mine, 0);
    expect_equal(open("x", 2), 2);
    expect_equal(finalize(3), 3);
    expect_equal(version(), 1);
} @test

the_raw_module_is_the_same_module :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(to_string(C.libversion()), sqlite_version());
    // The handle's type is the raw module's, so it passes straight.
    expect_equal(C.get_autocommit(db.handle), 1);
    q := prepare(db, "select 1");
    defer close(*q);
    expect_equal(C.stmt_readonly(q.handle), 1);
    raw: *C.sqlite3 = db.handle;
    expect(C.db_handle(q.handle) == raw);
} @test

close_zeroes_and_is_safe_twice :: (t: *Test) {
    db := memory_db();
    exec(db, "create table b(x); insert into b values (x'00')");
    q := prepare(db, "select 1");
    q.error.kind = .ERROR;
    close(*q);
    expect(q.handle == null);
    expect_equal(q.error.kind, Sqlite_Error_Kind.NONE);
    close(*q);

    blob, err := blob_open(db, "b", "x", 1);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    close(*blob);
    expect(blob.handle == null);
    expect(blob.db.handle == null);
    close(*blob);

    close(*db);
    close(*db);

    zero_db: Sqlite_Db;
    zero_stmt: Sqlite_Stmt;
    zero_blob: Sqlite_Blob;
    close(*zero_db);
    close(*zero_stmt);
    close(*zero_blob);
} @test

a_failed_open_is_safe_to_close :: (t: *Test) {
    db, err := open_sqlite("/nonexistent/folder/x.db");
    defer close(*db);
    expect_equal(err.kind, Sqlite_Error_Kind.CANTOPEN);

    other := memory_db(); defer close(*other);
    q, bad := prepare(other, "nonsense");
    defer close(*q);
    expect_equal(bad.kind, Sqlite_Error_Kind.ERROR);

    b, bad_blob := blob_open(other, "nosuch", "x", 1);
    defer close(*b);
    expect_equal(bad_blob.kind, Sqlite_Error_Kind.ERROR);
} @test

zero_values_fail_or_read_as_empty :: (t: *Test) {
    db: Sqlite_Db;
    s: Sqlite_Stmt;
    b: Sqlite_Blob;
    tx: Sqlite_Transaction;
    other := memory_db(); defer close(*other);

    // The first two used to give true, and a backup from a zero connection reported success.
    expect_equal(in_transaction(db), false);
    expect_equal(is_readonly(s), false);
    clear_bindings(s);
    reset(s);
    expect_equal(backup(db, other).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(backup(other, db).kind, Sqlite_Error_Kind.MISUSE);

    expect_equal(busy_timeout(db, 1).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(create_collation(db, "c", (a: string, b: string) -> int { return 0; }).kind, Sqlite_Error_Kind.MISUSE);
    _, blob_err := blob_open(db, "t", "c", 1);
    expect_equal(blob_err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(blob_read(b, .[]).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(blob_write(b, .[]).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(blob_size(b), 0);
    expect_equal(bind(s, ":x", 1).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(bind(s, ":x", "text").kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(bind(s, 1, "text").kind, Sqlite_Error_Kind.MISUSE);
    Fields :: struct { a: int; }
    expect_equal(bind_struct(s, Fields.{1}).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(parameter_count(s), 0);
    expect_equal(parameter_index(s, ":x"), 0);
    expect_equal(sql_text(s), "");
    expect_equal(expanded_sql(s), "");
    expect_equal(column_name(s, 0), "");
    expect_equal(column_index(s, "x"), -1);
    expect_equal(column_type(s, 0), Sqlite_Column_Type.NULL);
    expect_equal(is_null(s, 0), true);
    expect_equal(column(s, 0, string), "");
    expect_equal(column_or(s, 0, -1), -1);

    expect_equal(commit(*tx).kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(rollback(*tx).kind, Sqlite_Error_Kind.NONE);

    count := 0;
    for row: rows(*s) count += 1;
    expect_equal(count, 0);
    expect_equal(s.error.kind, Sqlite_Error_Kind.MISUSE);
} @test

error_text_is_one_line :: (t: *Test) {
    db := memory_db(); defer close(*db);
    none: Sqlite_Error;
    expect_equal(error_text(none), "no error");
    expect_equal(error_text(exec(db, "nonsense")), "ERROR: near \"nonsense\": syntax error");
} @test

failed_constraint_names_each_one :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "pragma foreign_keys = on");
    exec(db, "create table p(id integer primary key); create table t(a unique, b not null, c check (c > 0), d references p(id))");
    exec(db, "insert into p values (1)");
    expect_equal(exec(db, "insert into t values (1, 1, 1, 1)").kind, Sqlite_Error_Kind.NONE);
    expect_equal(failed_constraint(exec(db, "insert into t values (1, 1, 1, 1)")), Sqlite_Constraint.UNIQUE);
    expect_equal(failed_constraint(exec(db, "insert into t values (2, null, 1, 1)")), Sqlite_Constraint.NOT_NULL);
    expect_equal(failed_constraint(exec(db, "insert into t values (3, 1, 0, 1)")), Sqlite_Constraint.CHECK);
    expect_equal(failed_constraint(exec(db, "insert into t values (4, 1, 1, 9)")), Sqlite_Constraint.FOREIGN_KEY);
    expect_equal(failed_constraint(exec(db, "insert into p values (1)")), Sqlite_Constraint.PRIMARY_KEY);
    // The enum holds what the raw constants hold.
    expect_equal(cast(s32) C.CONSTRAINT | (cast(s32) Sqlite_Constraint.DATATYPE << 8), cast(s32) C.CONSTRAINT_DATATYPE);
    expect_equal(cast(s32) C.CONSTRAINT | (cast(s32) Sqlite_Constraint.CHECK << 8), cast(s32) C.CONSTRAINT_CHECK);
    none: Sqlite_Error;
    expect_equal(failed_constraint(none), Sqlite_Constraint.NONE);
} @test

distinct_types_bind_as_what_they_are :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Meters :: #type,isa int;
    Label :: #type,isa string;
    q := prepare(db, "select ?, ?");
    defer close(*q);
    length: Meters = 5;
    label: Label = xx "five";
    expect_equal(bind(q, 1, length).kind, Sqlite_Error_Kind.NONE);
    expect_equal(bind(q, 2, label).kind, Sqlite_Error_Kind.NONE);
    has_row := step(q);
    expect(has_row);
    expect_equal(column(q, 0, int), 5);
    expect_equal(column(q, 1, string), "five");
} @test
