// A small notes store in a real file: transactions, structs, full-text search, JSON and an SQL function.
// Run from the binding's folder:
//   jaic examples/notes.jai -import_dir .. -exe examples/notes.bin && ./examples/notes.bin
#import "Basic";
#import "File";
#import "File_Utilities";
#import "sqlite";

Note :: struct {
    id: int;
    title: string;
    body: string;
    tags: string;    // A JSON array.
}

add_note :: (insert: Sqlite_Stmt, note: Note) -> Sqlite_Error {
    err := bind_struct(insert, note);
    if err.kind return err;
    return exec(insert);
}

// All or nothing: if any note fails, the deferred rollback undoes the rest.
add_notes :: (db: Sqlite_Db, notes: [] Note) -> Sqlite_Error {
    tx, err := begin(db);
    if err.kind return err;
    defer rollback(*tx);

    insert:, err = prepare(db, "insert into notes(title, body, tags) values (:title, :body, :tags)");
    if err.kind return err;
    defer close(*insert);

    for notes {
        err = add_note(insert, it);
        if err.kind return err;
    }
    return commit(*tx);
}

main :: () {
    path := "examples/notes.db";
    if file_exists(path) file_delete(path);
    defer file_delete(path);

    db, err := open_sqlite(path);
    if err.kind { print("cannot open %: %\n", path, err.message); exit(1); }
    defer close(*db);

    err = exec(db, #string END
        pragma journal_mode = wal;
        create table notes(id integer primary key, title text not null unique, body text, tags text);
        create virtual table search using fts5(title, body, content = notes, content_rowid = id);
        create trigger notes_added after insert on notes begin
            insert into search(rowid, title, body) values (new.id, new.title, new.body);
        end;
    END);
    if err.kind { print("schema: %\n", err.message); exit(1); }

    notes := Note.[
        .{title = "Crème brûlée", body = "Custard with a burnt sugar top.", tags = "[\"food\", \"français\"]"},
        .{title = "SQLite", body = "An embedded database, in one C file.", tags = "[\"software\"]"},
        .{title = "数据库", body = "The Chinese word for database.", tags = "[\"software\", \"language\"]"},
    ];
    err = add_notes(db, notes);
    if err.kind { print("adding: %\n", err.message); exit(1); }

    // A second "SQLite" breaks the unique title, so "Valid" is rolled back along with it.
    duplicates := Note.[.{title = "Valid"}, .{title = "SQLite"}];
    err = add_notes(db, duplicates);
    print("expected failure: % (%)\n", err.kind, err.message);
    print("% notes\n\n", query_value(db, int, "select count(*) from notes"));

    // Search, with the same struct.
    print("matching 'database':\n");
    found := query_all(db, Note, "select n.* from search join notes n on n.id = search.rowid where search match ? order by rank", "database",, temp);
    for found print("  %: %\n", it.id, it.title);

    // Accents fold, so 'creme' finds 'Crème'.
    print("matching 'creme': %\n", query_value(db, string, "select title from search where search match 'creme'",, temp));

    // JSON in SQL.
    print("\ntagged software:\n");
    tagged := prepare(db, "select title from notes, json_each(notes.tags) where json_each.value = ? order by title");
    defer close(*tagged);
    bind(tagged, 1, "software");
    for row: rows(*tagged) print("  %\n", column(row, 0, string));

    // A Jai function in SQL.
    create_function(db, "word_count", (text: string) -> int {
        words := 0;
        inside := false;
        for text {
            space := it == #char " ";
            if !space && !inside words += 1;
            inside = !space;
        }
        return words;
    }, deterministic = true);
    print("\nwords in all bodies: %\n", query_value(db, int, "select sum(word_count(body)) from notes"));
}
