// Shared by the ORM tests. Everything these tests assert about what is stored goes through raw SQL on the connection,
// not through the ORM.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sqlite";
C :: Sqlite_C;
#import "sqlite/orm";
#import "Hash_Table";

Unix_Seconds :: #type,distinct s64;
Email :: #type,distinct string;

Status :: enum u8 { ACTIVE; BANNED :: 5; }
Perm :: enum_flags u8 { READ; WRITE; ADMIN; }
Color :: enum s32 { RED :: 1; GREEN :: 2; }

Org :: struct @table(orgs) {
    id:   s64;    @primary_key
    name: string; @unique
}

Person :: struct @table(people) {
    id:     s64;              @primary_key
    email:  string;           @unique @column(email_address)
    age:    int = 18;         @index @default(18)
    nick:   Orm_Nullable(string);
    state:  Status;
    perm:   Perm;
    org:    Orm_Nullable(Orm_Id(Org)); @on_delete(cascade)
    score:  float64;
    cache:  string;           @ignore
}

memory_db :: () -> Sqlite_Db {
    db, err := open_sqlite(":memory:");
    assert(err.kind == .NONE);
    exec(db, "PRAGMA foreign_keys = ON");
    return db;
}

// The first column of the first row of raw SQL, as text.
raw_text :: (db: Sqlite_Db, sql: string, args: ..Any) -> string {
    v, err := query_value(db, string, sql, ..args,, temp);
    assert(err.kind == .NONE, "% in %", err.message, sql);
    return v;
}

raw_int :: (db: Sqlite_Db, sql: string, args: ..Any) -> int {
    v, err := query_value(db, int, sql, ..args);
    assert(err.kind == .NONE, "% in %", err.message, sql);
    return v;
}

people_db :: () -> Sqlite_Db {
    db := memory_db();
    err := create_tables(db, Type.[Org, Person]);
    assert(err.kind == .NONE, "%", err.message);
    // Raw, so these tests do not depend on `insert`.
    exec(db, #string SQL
        insert into orgs(id, name) values (1, 'Acme'), (2, 'Globex');
        insert into people(id, email_address, age, nick, state, perm, org, score) values
          (1, 'ada@x',   36, 'A',  0, 3, 1, 1.5),
          (2, 'bob@y',   25, null, 5, 1, 1, 0.1),
          (3, 'cleo@x',  10, null, 0, 0, 2, 2.0),
          (4, 'o''neil', 70, 'O',  0, 4, null, 0.0);
    SQL);
    return db;
}

ids_of :: (rows: [] Person) -> [] s64 {
    out := NewArray(rows.count, s64,, temp);
    for rows out[it_index] = it.id;
    return out;
}

expect_ids :: (rows: [] Person, expected: ..s64, loc := #caller_location) {
    got := ids_of(rows);
    same := got.count == expected.count;
    if same for got if it != expected[it_index] same = false;
    expect(same, tprint("ids: got %, wanted %", got, expected), loc = loc);
}

#import "File";
#import "File_Utilities";

// A database file for this test: jacket gives each test its own scratch folder.
test_file :: (t: *Test, name: string) -> string {
    return tprint("%/%", temp_dir(t), name);
}

remove_test_file :: (path: string) {
    for string.["", "-wal", "-shm", "-journal"] {
        full := tprint("%1%2", path, it);
        if file_exists(full) file_delete(full);
    }
}

the_shared_table_data_is_what_these_tests_expect :: (t: *Test) {
    db := people_db(); defer close(*db);
    expect_equal(raw_int(db, "select count(*) from people"), 4);
    expect_equal(raw_int(db, "select count(*) from orgs"), 2);
} @test
