// Real files, in a scratch folder under target/ that the tests clear up. Also UTF-8, both in data and in paths.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "sqlite";

// Each test gets its own path, since tests may run in any order.
scratch_path :: (name: string) -> string {
    folder := tprint("%../target/test-scratch", #filepath);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    path := tprint("%/%", folder, name);
    remove_database(path);
    return path;
}

remove_database :: (path: string) {
    for string.["", "-wal", "-shm", "-journal"] {
        file := tprint("%1%2", path, it);
        if file_exists(file) file_delete(file);
    }
}

file_database_survives_reopening :: (t: *Test) {
    path := scratch_path("reopen.db");
    defer remove_database(path);
    expect(!file_exists(path));
    {
        db, err := open_sqlite(path);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE);
        defer close(*db);
        expect_equal(exec(db, "create table notes(id integer primary key, body text); insert into notes(body) values ('first')").kind, Sqlite_Error_Kind.NONE);
        expect_equal(exec(db, "insert into notes(body) values (?)", "second").kind, Sqlite_Error_Kind.NONE);
    }
    expect(file_exists(path));

    // A real SQLite file, by its documented header.
    bytes, read_ok := read_entire_file(path);
    defer free(bytes);
    expect(read_ok);
    expect(bytes.count >= 4096);
    expect(begins_with(bytes, "SQLite format 3\0"));

    db, err := open_sqlite(path, .READWRITE);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    defer close(*db);
    expect_equal(query_value(db, int, "select count(*) from notes"), 2);
    expect_equal(query_value(db, string, "select body from notes where id = 2",, temp), "second");
} @test

read_only_connections_cannot_write :: (t: *Test) {
    path := scratch_path("readonly.db");
    defer remove_database(path);
    {
        db := open_sqlite(path);
        defer close(*db);
        exec(db, "create table t(a); insert into t values (1)");
    }
    db, err := open_sqlite(path, .READONLY);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    defer close(*db);
    expect_equal(query_value(db, int, "select a from t"), 1);
    write := exec(db, "insert into t values (2)");
    expect_equal(write.kind, Sqlite_Error_Kind.READONLY);
    expect_equal(write.message, "attempt to write a readonly database");
} @test

opening_can_fail :: (t: *Test) {
    missing := scratch_path("no-such-folder/x.db");
    db, err := open_sqlite(missing);
    expect_equal(err.kind, Sqlite_Error_Kind.CANTOPEN);
    expect_equal(err.message, "unable to open database file");
    expect(db.handle == null);
    close(*db);

    // Without CREATE, a missing file is an error rather than a new database.
    absent := scratch_path("absent.db");
    _, not_created := open_sqlite(absent, .READWRITE);
    expect_equal(not_created.kind, Sqlite_Error_Kind.CANTOPEN);
    expect(!file_exists(absent));

    // A file that is not a database opens lazily, and fails on first use.
    junk := scratch_path("junk.db");
    defer remove_database(junk);
    write_entire_file(junk, "this is not a database at all, it is just some text that goes on long enough");
    bad, opened := open_sqlite(junk);
    expect_equal(opened.kind, Sqlite_Error_Kind.NONE);
    defer close(*bad);
    use := exec(bad, "select * from sqlite_master");
    expect_equal(use.kind, Sqlite_Error_Kind.NOTADB);
    expect_equal(use.message, "file is not a database");
} @test

second_connection_sees_locks_and_commits :: (t: *Test) {
    path := scratch_path("locks.db");
    defer remove_database(path);
    a := open_sqlite(path); defer close(*a);
    b := open_sqlite(path); defer close(*b);
    exec(a, "create table t(x)");

    tx := begin(a, .IMMEDIATE);
    defer rollback(*tx);
    exec(a, "insert into t values (1)");

    // b doesn't wait, so it is told at once.
    write := exec(b, "insert into t values (2)");
    expect_equal(write.kind, Sqlite_Error_Kind.BUSY);
    expect_equal(write.message, "database is locked");
    expect_equal(busy_timeout(b, 1).kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(b, "insert into t values (2)").kind, Sqlite_Error_Kind.BUSY);
    expect_equal(query_value(b, int, "select count(*) from t"), 0);    // Can't see the uncommitted row.

    expect_equal(commit(*tx).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(b, int, "select count(*) from t"), 1);
    expect_equal(exec(b, "insert into t values (2)").kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(a, int, "select sum(x) from t"), 3);
} @test

wal_mode_works_on_file_databases :: (t: *Test) {
    path := scratch_path("wal.db");
    defer remove_database(path);
    db := open_sqlite(path);
    defer close(*db);
    expect_equal(query_value(db, string, "pragma journal_mode = wal",, temp), "wal");
    expect_equal(exec(db, "create table t(x); insert into t values (1)").kind, Sqlite_Error_Kind.NONE);
    expect(file_exists(tprint("%-wal", path)));
    expect_equal(query_value(db, int, "select x from t"), 1);
} @test

backup_saves_memory_to_a_file :: (t: *Test) {
    path := scratch_path("backup.db");
    defer remove_database(path);
    memory := memory_db(); defer close(*memory);
    exec(memory, "create table t(a); insert into t values ('saved')");
    {
        file := open_sqlite(path);
        defer close(*file);
        expect_equal(backup(memory, file).kind, Sqlite_Error_Kind.NONE);
    }
    reopened := open_sqlite(path, .READONLY);
    defer close(*reopened);
    expect_equal(query_value(reopened, string, "select a from t",, temp), "saved");
} @test

unicode_paths_work :: (t: *Test) {
    path := scratch_path("données_数据库_🎉.db");
    defer remove_database(path);
    db, err := open_sqlite(path);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(db, "create table t(a)").kind, Sqlite_Error_Kind.NONE);
    close(*db);
    expect(file_exists(path));
} @test

unicode_round_trips :: (t: *Test) {
    db := memory_db(); defer close(*db);
    // One-, two-, three- and four-byte UTF-8.
    text := "aé数🎉";
    expect_equal(text.count, 1 + 2 + 3 + 4);
    expect_equal(query_value(db, string, "select ?", text,, temp), text);
    expect_equal(query_value(db, int, "select length(?)", text), 4);
    expect_equal(query_value(db, int, "select length(cast(? as blob))", text), 10);
    expect_equal(query_value(db, string, "select hex(?)", text,, temp), "61C3A9E695B0F09F8E89");
    expect_equal(query_value(db, int, "select unicode(?)", "数"), 0x6570);
    expect_equal(query_value(db, string, "select char(0x1F389)",, temp), "🎉");
    expect_equal(query_value(db, string, "select substr(?, 3, 1)", text,, temp), "数");
    expect_equal(query_value(db, int, "select instr(?, '🎉')", text), 4);
    // Literals in the SQL itself, and in identifiers.
    expect_equal(query_value(db, string, "select 'héllo' || ' 世界'",, temp), "héllo 世界");
    expect_equal(exec(db, "create table 表(名前 text)").kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(db, "insert into 表 values (?)", "こんにちは").kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(db, string, "select 名前 from 表",, temp), "こんにちは");

    // A member with such a name only exists with Jacket: the official compiler has ASCII names, so it mustn't see this.
    #if #exists(BUILD_OS) {
        #insert #string JAI
            Row :: struct { 名前: string; }
            row := query_row(db, Row, "select 名前 from 表",, temp);
            expect_equal(row.名前, "こんにちは");
JAI;
    }

    // Error messages carry it too.
    err := exec(db, "select * from 無い");
    expect_equal(err.message, "no such table: 無い");

    // Functions pass it through, counting bytes.
    create_function(db, "byte_count", (s: string) -> int { return s.count; });
    expect_equal(query_value(db, int, "select byte_count(?)", "🎉"), 4);
    create_function(db, "wrap", (s: string) -> string { return tprint("«%»", s); });
    expect_equal(query_value(db, string, "select wrap('数')",, temp), "«数»");

    // JSON and full-text search both understand it. unicode61 folds case and accents beyond ASCII.
    expect_equal(query_value(db, string, "select json_extract(?, '$.名')", "{\"名\": \"値🎉\"}",, temp), "値🎉");
    exec(db, "create virtual table docs using fts5(body)");
    exec(db, "insert into docs values (?)", "Crème BRÛLÉE au café");
    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'creme'"), 1);
    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'brulee'"), 1);
    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'cafe'"), 1);
    expect_equal(query_value(db, int, "select count(*) from docs where docs match 'tea'"), 0);
} @test
