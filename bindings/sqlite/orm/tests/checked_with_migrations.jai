// SQL checked while compiling against the migrations and with a list of functions: tables without a model (full-text,
// views, a trigger's), a renamed column, and functions of the program's. What they refuse is in compile_fail/extra_*;
// these prove the good path, and that what was checked runs.

#import "sqlite";
#import "sqlite/orm";
#import "String";

Extra_Note :: struct @table(x_notes) {
    id:     s64; @primary_key
    title:  string;
    author: string;
}
EXTRA_SCHEMA :: Type.[Extra_Note];

// The models have x_notes. The rest is the migrations' alone, and the column was named otherwise first.
EXTRA_MIGRATIONS :: Orm_Migration.[
    .{1, "0001_notes.sql", "CREATE TABLE x_notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, writer TEXT NOT NULL) STRICT;"},
    .{2, "0002_search.sql", #string SQL
        CREATE VIRTUAL TABLE x_search USING fts5(title, content);
        CREATE VIEW x_by_author AS SELECT writer AS author, count(*) AS notes FROM x_notes GROUP BY writer;
SQL},
    .{3, "0003_audit.sql", #string SQL
        CREATE TABLE x_audit (note INTEGER NOT NULL, said TEXT NOT NULL);
        CREATE TRIGGER x_notes_audit AFTER INSERT ON x_notes BEGIN
            INSERT INTO x_audit (note, said) VALUES (new.id, 'added');
        END;
SQL},
    .{4, "0004_author.sql", "ALTER TABLE x_notes RENAME COLUMN writer TO author;"},
];
EXTRA_FUNCTIONS :: Orm_Function.[.{"x_shout", 1}, .{"x_any", -1}];

from_migrations :: #bake_arguments fetch_checked(schema = EXTRA_SCHEMA, migrations = EXTRA_MIGRATIONS, functions = EXTRA_FUNCTIONS);

Extra_Hit     :: struct { id: s64; title: string; }
Extra_Author  :: struct { author: string; notes: int; }
Extra_Audit   :: struct { note: s64; said: string; }
Extra_Shouted :: struct { loud: string; n: int; }

extra_db :: () -> Sqlite_Db {
    db := memory_db();
    applied, err := migrate(db, EXTRA_MIGRATIONS);
    assert(err.kind == .NONE && applied == 4, err.message);
    create_function(db, "x_shout", (s: string) -> string { return to_upper_copy(s,, temp); }, deterministic = true);
    // Any number of arguments: through the C API, as create_function takes a fixed number.
    Sqlite_C.create_function_v2(db.handle, temp_c_string("x_any"), -1, Sqlite_C.UTF8, null, how_many, null, null, null);
    return db;
}

how_many :: (call: *Sqlite_C._context, count: s32, values: **Sqlite_C.value) #c_call {
    Sqlite_C.result_int(call, count);
}

the_migrations_tables_views_and_triggers_are_checked :: (t: *Test) {
    #run check_migrations(EXTRA_SCHEMA, EXTRA_MIGRATIONS);
    db := extra_db(); defer close(*db);
    _, added := insert_id(db, Extra_Note.{title = "Lists", author = "ann"});
    expect_equal(added.kind, Sqlite_Error_Kind.NONE, added.message);
    exec(db, "INSERT INTO x_search (rowid, title, content) VALUES (1, 'Lists', 'arrays and slices'), (2, 'Maps', 'hash tables')");

    hits, err := from_migrations(db, Extra_Hit, "select rowid as id, title from x_search where x_search match ? order by rank", "slices");
    defer free_rows(hits);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(hits.count, 1);
    expect_equal(hits[0].title, "Lists");

    authors, err2 := from_migrations(db, Extra_Author, "select author, notes from x_by_author");
    defer free_rows(authors);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE, err2.message);
    expect_equal(authors[0].author, "ann");

    audit, err3 := from_migrations(db, Extra_Audit, "select note, said from x_audit");
    defer free_rows(audit);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE, err3.message);
    expect_equal(audit.count, 1);
    expect_equal(audit[0].said, "added");

    // The column by its new name, which is the model's.
    notes, err4 := from_migrations(db, Extra_Note, "select id, title, author from x_notes");
    defer free_rows(notes);
    expect_equal(err4.kind, Sqlite_Error_Kind.NONE, err4.message);
    expect_equal(notes[0].author, "ann");

    // The ledger that migrate keeps is there too.
    Version :: struct { version: int; }
    versions, err5 := from_migrations(db, Version, "select version from orm_migrations order by version");
    defer free_rows(versions);
    expect_equal(versions.count, 4, err5.message);
} @test

functions_of_the_list_are_checked_by_name_and_arguments :: (t: *Test) {
    db := extra_db(); defer close(*db);
    insert_id(db, Extra_Note.{title = "a", author = "ann"});
    rows, err := from_migrations(db, Extra_Shouted, "select x_shout(author) as loud, x_any(1, 2, 3) as n from x_notes");
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(rows[0].loud, "ANN");
    expect_equal(rows[0].n, 3);

    // Without migrations, against the models' tables.
    by_models :: #bake_arguments fetch_checked(schema = EXTRA_SCHEMA, functions = EXTRA_FUNCTIONS);
    again, err2 := by_models(db, Extra_Shouted, "select x_shout(title) as loud, x_any() as n from x_notes");
    defer free_rows(again);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE, err2.message);
    expect_equal(again[0].loud, "A");
    #run check_sql(EXTRA_SCHEMA, "update x_notes set title = x_shout(title) where id = ?", functions = EXTRA_FUNCTIONS);
} @test

// A function in an index: replaying it needs the function, and check_migrations takes the list too.
INDEXED_MIGRATIONS :: Orm_Migration.[
    .{1, "0001_notes.sql", "CREATE TABLE x_notes (id INTEGER PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL) STRICT;"},
    .{2, "0002_loud.sql", "CREATE INDEX x_notes_loud ON x_notes (x_shout(title));"},
];

a_function_in_an_index_replays :: (t: *Test) {
    #run check_migrations(EXTRA_SCHEMA, INDEXED_MIGRATIONS, functions = EXTRA_FUNCTIONS);
    #run check_sql(EXTRA_SCHEMA, "select id from x_notes where x_shout(title) = ?", migrations = INDEXED_MIGRATIONS, functions = EXTRA_FUNCTIONS);
    db := memory_db(); defer close(*db);
    create_function(db, "x_shout", (s: string) -> string { return to_upper_copy(s,, temp); }, deterministic = true);
    _, err := migrate(db, INDEXED_MIGRATIONS);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
} @test

// Two lists in one program, each checked against its own tables.
FIRST_LIST  :: Orm_Migration.[.{1, "0001_a.sql", "CREATE TABLE x_first (a INTEGER NOT NULL);"}];
SECOND_LIST :: Orm_Migration.[.{1, "0001_b.sql", "CREATE TABLE x_second (b INTEGER NOT NULL);"}];
by_first  :: #bake_arguments fetch_checked(schema = EXTRA_SCHEMA, migrations = FIRST_LIST);
by_second :: #bake_arguments fetch_checked(schema = EXTRA_SCHEMA, migrations = SECOND_LIST);

two_lists_are_two_databases :: (t: *Test) {
    A :: struct { a: int; }
    B :: struct { b: int; }
    db := memory_db(); defer close(*db);
    migrate(db, FIRST_LIST);
    exec(db, "CREATE TABLE x_second (b INTEGER NOT NULL); INSERT INTO x_first VALUES (1); INSERT INTO x_second VALUES (2);");
    a, err := by_first(db, A, "select a from x_first");
    defer free_rows(a);
    b, err2 := by_second(db, B, "select b from x_second");
    defer free_rows(b);
    expect_equal(a[0].a, 1, err.message);
    expect_equal(b[0].b, 2, err2.message);
} @test

migrations_check_interpolated_sql :: (t: *Test) {
    db := extra_db(); defer close(*db);
    exec(db, "INSERT INTO x_search (rowid, title, content) VALUES (7, 'Sets', 'unions')");
    words := "unions";
    hits, err := query(db, Extra_Hit, "select rowid as id, title from x_search where x_search match %words", migrations = EXTRA_MIGRATIONS);
    defer free_rows(hits);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(hits[0].id, 7);
} @test

// Given empty, the lists change nothing: the same tables as without them.
empty_lists_are_the_models :: (t: *Test) {
    #run check_sql(EXTRA_SCHEMA, "select author from x_notes", migrations = .[], functions = .[]);
    db := memory_db(); defer close(*db);
    create_tables(db, EXTRA_SCHEMA);
    Author :: struct { author: string; }
    rows, err := fetch_checked(db, EXTRA_SCHEMA, Author, "select author from x_notes", migrations = .[], functions = .[]);
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
} @test
