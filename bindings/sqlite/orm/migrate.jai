// Explicit, forward-only migrations: numbered SQL files embedded at compile time, run in order, and recorded with a
// digest so that a changed file is noticed.

#scope_export

// One numbered SQL file. See [load_migrations].
Orm_Migration :: struct {
    version: int;
    name: string;           // The file name.
    sql: string;
}

// Code for a migration that SQL can't express, such as filling a column by a rule in your program: see [migrate].
Orm_Migration_Code :: struct {
    version: int;                              // The migration it belongs to.
    run: (db: Sqlite_Db) -> Sqlite_Error;
}

// Where a migration stands, as told by [migration_status].
Orm_Migration_Status :: enum u8 {
    PENDING;        // Not run yet.
    APPLIED;        // Run, and the text still matches.
    MODIFIED;       // Run, and the text has changed since.
    MISSING;        // Recorded as run, but not in this program's list.
    OUT_OF_ORDER;   // Not run, though a later one has been.
}

// One entry from [migration_status].
Orm_Migration_State :: struct {
    version: int;
    name: string;
    status: Orm_Migration_Status;
}

// Reads `NNNN_name.sql` files from a folder relative to the calling file, at compile time, so nothing is needed on disk
// when the program runs. A bad name or a repeated number is a compile error.
//
// ```jai,ignore
// MIGRATIONS :: #run load_migrations("db/migrations");
// applied, err := migrate(db, MIGRATIONS);
// ```
load_migrations :: (folder: string, loc := #caller_location) -> [] Orm_Migration {
    directory := tprint("%/%", directory_of(loc.fully_pathed_filename), folder);

    files := file_list(directory);
    if !files.count {
        compiler_report(tprint("load_migrations: no files in %", directory), loc);
        return .[];
    }
    out: [..] Orm_Migration;
    for path: files {
        short := path;
        i := last_separator(short);
        if i >= 0 short = slice(short, i + 1, short.count - i - 1);
        version, ok := migration_version(short);
        if !ok {
            compiler_report(tprint("load_migrations: % should be named like 0001_add_users.sql", short), loc);
            return .[];
        }
        text, read_ok := read_entire_file(path);
        if !read_ok {
            compiler_report(tprint("load_migrations: could not read %", path), loc);
            return .[];
        }
        for out {
            if it.version == version {
                // Named in order, since file_list's order depends on the file system.
                first, second := it.name, short;
                if compare(first, second) > 0 first, second = second, first;
                compiler_report(tprint("load_migrations: % and % have the same number", first, second), loc);
                return .[];
            }
        }
        // [migrate] refuses to run it. Only a warning here, as a file that has run can't be changed any more.
        _, problem := migration_options(text);
        if problem compiler_report(tprint("load_migrations: in %, %", short, problem), loc, mode = .WARNING);
        array_add(*out, .{version = version, name = copy_string(short), sql = text});
    }
    sort_migrations(out);
    return out;
}

// Runs the migrations not yet recorded, in order, each in its own IMMEDIATE transaction, and returns how many ran. A
// failure rolls back that migration, stops, and names it. It refuses to start if a recorded migration has changed, is
// missing from the list, or a new one sorts before a recorded one, since those mean this database and this program
// disagree about history: `allow_modified` and `allow_out_of_order` override.
//
// Two connections can race: each takes the write lock and looks again, so a migration runs once. The others wait as long as their busy timeout, and then fail with
// `.BUSY`, having changed nothing. A migration of many rows, or a busy disk, can take longer than the 5 seconds of `open_database`: see its `busy_milliseconds`.
//
// `code` gives procedures to run with a migration, after its SQL and before it's recorded, so a failure undoes both and
// it runs again next time. A numbered file still marks the place: one holding only a comment is fine, and its digest
// covers only its text, so changing the procedure isn't noticed. [check_migrations] replays the SQL alone.
//
// A line among the comments at the top of a file can change how it runs. One that isn't read, for where it is or how it's written, is an error:
//   - `-- orm: foreign-keys-off`: foreign keys are off around the transaction, and checked before commit. Use it to make a table again. With them on,
//     dropping the old table deletes the rows that refer to it, so dropping a table that another one refers to is an error then.
//   - `-- orm: no-transaction`: runs outside a transaction. If it fails, it may be left half done.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     MIGRATIONS :: Orm_Migration.[.{1, "0001_users.sql", "CREATE TABLE users (id INTEGER PRIMARY KEY);"}];
//     applied, err := migrate(db, MIGRATIONS);
//     assert(err.kind == .NONE && applied == 1);
//
//     states, err2 := migration_status(db, MIGRATIONS);
//     defer free_rows(states);
//     assert(err2.kind == .NONE && states[0].status == .APPLIED);
// }
// ```
migrate :: (db: $D, migrations: [] Orm_Migration, allow_modified := false, allow_out_of_order := false, code: [] Orm_Migration_Code = .[]) -> applied: int, Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    applied, err := run_migrations(orm_db(db), migrations, allow_modified, allow_out_of_order, code);
    return applied, err;
}

// Where each migration stands, in version order, without changing anything but creating the ledger table. The array and
// its names are in `context.allocator`: free them with `free_rows`, or pass `,, temp`.
migration_status :: (db: $D, migrations: [] Orm_Migration) -> [] Orm_Migration_State, Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    states, err := migration_states(orm_db(db), migrations);
    return states, err;
} @UseResult

#scope_module

LEDGER_SQL :: "CREATE TABLE IF NOT EXISTS orm_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, digest TEXT NOT NULL, applied_at INTEGER NOT NULL DEFAULT (unixepoch())) STRICT";

last_separator :: (path: string) -> int {
    return max(find_index_from_right(path, #char "/"), find_index_from_right(path, #char "\\"));
}

directory_of :: (path: string) -> string {
    return slice(path, 0, last_separator(path));
}

migration_version :: (name: string) -> int, ok: bool {
    if !ends_with(name, ".sql") return 0, false;
    digits := 0;
    value := 0;
    for i: 0..name.count - 1 {
        c := name[i];
        if c < #char "0" || c > #char "9" break;
        value = value * 10 + (c - #char "0");
        digits += 1;
    }
    if digits == 0 || digits >= name.count || name[digits] != #char "_" return 0, false;
    return value, true;
}

sort_migrations :: (list: [] Orm_Migration) {
    for i: 1..list.count - 1 {
        item := list[i];
        j := i;
        while j > 0 && list[j - 1].version > item.version {
            list[j] = list[j - 1];
            j -= 1;
        }
        list[j] = item;
    }
}

// FNV-1a. It only has to notice accidental edits, not resist an attacker with write access to your migrations.
migration_digest :: (sql: string) -> string {
    h: u64 = 14695981039346656037;
    for i: 0..sql.count - 1 {
        h ^= sql[i];
        h = cast,no_check(u64) (h * 1099511628211);
    }
    return tprint("%", formatInt(h, base = 16, minimum_digits = 16));
}

Migration_Options :: struct { foreign_keys_off: bool; no_transaction: bool; }

// What the `-- orm:` lines among the comments and empty lines at the top of a file say. One that isn't read is a problem, wherever it is and however it's
// written: a mistake in it would be a migration without what it asks for.
migration_options :: (sql: string) -> Migration_Options, problem: string {
    out: Migration_Options;
    at_the_top := true;
    for line: split(sql, "\n",, temp) {
        text := trim(line);
        if begins_with(text, "\xEF\xBB\xBF") text = trim(slice(text, 3, text.count - 3));    // A byte order mark.
        if !text continue;
        if !begins_with(text, "--") {
            at_the_top = false;
            continue;
        }
        comment := trim(text, "- \t\r");
        if !is_option_line(comment) continue;
        KNOWN :: "The options are `-- orm: foreign-keys-off` and `-- orm: no-transaction`";
        if !begins_with(comment, "orm:") return out, tprint("the line `%` isn't written as an option is. %", text, KNOWN);
        if !at_the_top return out, tprint("the line `%` is only read at the top of the file, before the first statement", text);
        for split(slice(comment, 4, comment.count - 4), " ",, temp) {
            word := trim(it, " ,\t");
            if !word continue;
            if word == "foreign-keys-off"    out.foreign_keys_off = true;
            else if word == "no-transaction" out.no_transaction = true;
            else return out, tprint("the line `%` has the unknown option `%`. %", text, word, KNOWN);
        }
    }
    if out.foreign_keys_off && out.no_transaction return out, "`foreign-keys-off` and `no-transaction` can't go together: the check of the foreign keys before the commit would undo nothing";
    return out, "";
}

// Is it meant as one? It begins with `orm:`, or it's nothing but an option's name in some spelling. `-- ORM: see ticket 12` is a comment like any other.
is_option_line :: (comment: string) -> bool {
    if begins_with(comment, "orm:") return true;
    letters: String_Builder;
    letters.allocator = temp;
    for 0..comment.count - 1 {
        c := to_lower(comment[it]);
        if c >= #char "a" && c <= #char "z" append(*letters, c);
    }
    word := builder_to_string(*letters,, temp);
    if begins_with(word, "orm") word = slice(word, 3, word.count - 3);
    for string.["foreignkeysoff", "foreignkeyoff", "foreignkeys", "noforeignkeys", "notransaction", "notransactions"] if word == it return true;
    return false;
}

// Runs the statements one by one. While foreign keys are on, dropping a table deletes the rows of others that refer to it, or their references, without a word.
// So that's an error, whatever the file says at its top.
run_statements :: (db: Sqlite_Db, sql: string) -> Sqlite_Error {
    rest := sql;
    while rest {
        s, tail, err := prepare_next(db, rest);
        defer close(*s);
        text := slice(rest, 0, rest.count - tail.count);
        rest = tail;
        if err.kind {
            if err.kind != .MISUSE return err;
            if !text return .{};    // What is left holds no statement.
            continue;               // Only a comment, or a semicolon.
        }
        err = refuse_dropping_a_parent(db, s, text);
        if err.kind return err;
        err = exec(s);
        if err.kind return err;
    }
    return .{};
}

// A statement may come with semicolons, spaces and comments in front, and EXPLAIN only takes the last two.
without_what_comes_before :: (statement: string) -> string {
    text := statement;
    while text {
        if text[0] == #char ";" || text[0] <= #char " " {
            text = slice(text, 1, text.count - 1);
        } else if begins_with(text, "--") {
            end := find_index_from_left(text, #char "\n");
            if end < 0 return "";
            text = slice(text, end + 1, text.count - end - 1);
        } else if begins_with(text, "/*") {
            end := find_index_from_left(text, "*/", 2);
            if end < 0 return "";
            text = slice(text, end + 2, text.count - end - 2);
        } else {
            break;
        }
    }
    return text;
}

refuse_dropping_a_parent :: (db: Sqlite_Db, prepared: Sqlite_Stmt, statement: string) -> Sqlite_Error {
    if !contains(to_lower_copy(statement,, temp), "drop") return .{};
    if C.stmt_isexplain(prepared.handle) != 0 return .{};    // It runs nothing.
    on, err := query_value(db, int, "PRAGMA foreign_keys");
    if err.kind || !on return err;
    // SQLite says itself which table a statement drops, however its name is written. An authorizer would too, but the program may have its own, and
    // there's no way to put that back.
    Operation :: struct { opcode: string; p1: int; p4: string; }
    s, explain_error := prepare(db, tprint("EXPLAIN %", without_what_comes_before(statement)));
    if explain_error.kind return orm_error(.ERROR, tprint("SQLite didn't say whether this drops a table that others refer to, so it wasn't run: % (%)", explain_error.message, statement));
    defer close(*s);
    dropped: [..] Operation;
    dropped.allocator = temp;
    for row: rows(*s) {
        if column(row, "opcode", string) != "DropTable" continue;
        array_add(*dropped, .{p1 = column(row, "p1", int), p4 = copy_string(column(row, "p4", string),, temp)});
    }
    if s.error.kind return s.error;
    for dropped {
        dropped_name := it.p4;
        schema: string;
        schema, err = query_value(db, string, "SELECT name FROM pragma_database_list WHERE seq = ?", it.p1,, temp);
        if err.kind return err;
        Reference :: struct { child: string; from_: string; }
        references: [] Reference;
        references, err = query_all(db, Reference, tprint("SELECT s.name AS child, k.\"from\" AS from_ FROM %.sqlite_schema AS s, pragma_foreign_key_list(s.name, ?1) AS k WHERE s.type = 'table' AND k.\"table\" = ?2 COLLATE NOCASE AND s.name <> ?2 COLLATE NOCASE ORDER BY s.name", sql_name(schema)), schema, it.p4,, temp);
        if err.kind return err;
        for references {
            // Where no row refers to it, nothing can be lost, and a new database gets past the old files that nobody can change any more.
            refers: int;
            refers, err = query_value(db, int, tprint("SELECT EXISTS (SELECT 1 FROM %.% WHERE % IS NOT NULL)", sql_name(schema), sql_name(it.child), sql_name(it.from_)));
            if err.kind return err;
            if refers return orm_error(.CONSTRAINT, tprint("dropping % while foreign keys are on would delete or change the rows of %, which refer to it. To make the table again, put this line at the top of the file: -- orm: foreign-keys-off. If both tables are to go, drop % first", dropped_name, it.child, it.child));
        }
    }
    return .{};
}

Ledger_Row :: struct { version: int; name: string; digest: string; }

migration_states :: (db: Sqlite_Db, migrations: [] Orm_Migration) -> [] Orm_Migration_State, Sqlite_Error {
    out: [..] Orm_Migration_State;
    err := exec(db, LEDGER_SQL);
    if err.kind return out, err;
    ledger: [] Ledger_Row;
    ledger, err = query_all(db, Ledger_Row, "SELECT version, name, digest FROM orm_migrations ORDER BY version",, temp);
    if err.kind return out, err;

    highest := -1;
    for ledger if it.version > highest highest = it.version;
    for m: migrations {
        state: Orm_Migration_State;
        state.version = m.version;
        state.name = copy_string(m.name);
        recorded: *Ledger_Row;
        for * ledger if it.version == m.version recorded = it;
        if recorded {
            state.status = ifx recorded.digest == migration_digest(m.sql) then Orm_Migration_Status.APPLIED else .MODIFIED;
        } else {
            state.status = ifx m.version < highest then Orm_Migration_Status.OUT_OF_ORDER else .PENDING;
        }
        array_add(*out, state);
    }
    for row: ledger {
        known := false;
        for migrations if it.version == row.version known = true;
        if !known array_add(*out, .{row.version, copy_string(row.name), .MISSING});
    }
    return out, .{};
}

run_migrations :: (db: Sqlite_Db, migrations: [] Orm_Migration, allow_modified: bool, allow_out_of_order: bool, code: [] Orm_Migration_Code) -> int, Sqlite_Error {
    if in_transaction(db) return 0, orm_error(.MISUSE, "migrate: a transaction is open. Migrations open their own");
    for c: code {
        known := false;
        for migrations if it.version == c.version known = true;
        if !known return 0, orm_error(.MISUSE, tprint("migrate: code is given for migration %, which isn't in the list", c.version));
    }

    states, err := migration_states(db, migrations,, temp);
    if err.kind return 0, with_wait(db, err);
    for states {
        if it.status == {
            case .MODIFIED;
                if !allow_modified return 0, orm_error(.ERROR, tprint("migration % was edited after it ran", it.name));
            case .MISSING;
                return 0, orm_error(.ERROR, tprint("migration % has run on this database, but this program doesn't have it", it.name));
            case .OUT_OF_ORDER;
                if !allow_out_of_order return 0, orm_error(.ERROR, tprint("migration % has not run, but a later one has", it.name));
        }
    }

    // Before any of them runs.
    for states {
        if it.status != .PENDING && it.status != .OUT_OF_ORDER continue;
        for m: migrations {
            if m.version != it.version continue;
            _, problem := migration_options(m.sql);
            if problem return 0, orm_error(.ERROR, tprint("migration %: %. Nothing was changed", m.name, problem));
        }
    }

    applied := 0;
    for m: migrations {
        ran, failure := run_one_migration(db, m, code);
        if failure.kind {
            out := with_wait(db, without_path_error(failure));
            out.message = tprint("migration %: %", m.name, out.message);
            return applied, out;
        }
        if ran applied += 1;
    }
    return applied, .{};
}

// "database is locked" doesn't say that it waited, nor how long.
with_wait :: (db: Sqlite_Db, err: Sqlite_Error) -> Sqlite_Error {
    if err.kind != .BUSY return err;
    waited, problem := query_value(db, int, "PRAGMA busy_timeout");
    if problem.kind return err;
    out := err;
    out.message = tprint("% by another connection for longer than the busy timeout, % ms. It may be migrating, or the disk may be busy. Try again, or wait longer: busy_milliseconds in open_database", err.message, waited);
    return out;
}

run_migration_code :: (db: Sqlite_Db, m: Orm_Migration, code: [] Orm_Migration_Code) -> Sqlite_Error {
    for code {
        if it.version != m.version continue;
        err := it.run(db);
        if err.kind return err;
    }
    return .{};
}

run_one_migration :: (db: Sqlite_Db, m: Orm_Migration, code: [] Orm_Migration_Code) -> ran: bool, Sqlite_Error {
    options, problem := migration_options(m.sql);
    if problem {
        ran, err := query_value(db, int, "SELECT count(*) FROM orm_migrations WHERE version = ?", m.version);
        if err.kind return false, err;
        if ran return false, .{};    // From before this was an error. It can't be changed any more.
        return false, orm_error(.ERROR, problem);
    }
    if options.no_transaction {
        already, err := query_value(db, int, "SELECT count(*) FROM orm_migrations WHERE version = ?", m.version);
        if err.kind return false, err;
        if already return false, .{};
        err = run_statements(db, m.sql);
        if err.kind return false, err;
        err = run_migration_code(db, m, code);
        if err.kind return false, err;
        return true, record_migration(db, m);
    }

    foreign_keys_off := options.foreign_keys_off;
    restore_foreign_keys := false;
    if foreign_keys_off {
        // This does nothing inside a transaction, which is why it comes first, and why it is checked.
        was_on, err := query_value(db, int, "PRAGMA foreign_keys");
        if err.kind return false, err;
        restore_foreign_keys = was_on != 0;
        err = exec(db, "PRAGMA foreign_keys = OFF");
        if err.kind return false, err;
    }
    defer if restore_foreign_keys exec(db, "PRAGMA foreign_keys = ON");

    // A file may turn it on to make a table again, as those that plans wrote up to 3.54.1-1 do, and one that fails doesn't turn it off.
    defer if contains(to_lower_copy(m.sql,, temp), "legacy_alter_table") exec(db, "PRAGMA legacy_alter_table = OFF");

    err := exec(db, "BEGIN IMMEDIATE");
    if err.kind return false, err;
    defer if in_transaction(db) exec(db, "ROLLBACK");

    // Now that we hold the write lock, look again: another connection may have got here first.
    already:, err = query_value(db, int, "SELECT count(*) FROM orm_migrations WHERE version = ?", m.version);
    if err.kind return false, err;
    if already return false, .{};

    err = run_statements(db, m.sql);
    if err.kind return false, err;
    err = run_migration_code(db, m, code);
    if err.kind return false, err;
    if foreign_keys_off {
        err = check_foreign_keys(db);
        if err.kind return false, err;
    }
    err = record_migration(db, m);
    if err.kind return false, err;
    err = exec(db, "COMMIT");
    if err.kind return false, err;
    return true, .{};
}

record_migration :: (db: Sqlite_Db, m: Orm_Migration) -> Sqlite_Error {
    return exec(db, "INSERT INTO orm_migrations (version, name, digest) VALUES (?, ?, ?)", m.version, m.name, migration_digest(m.sql));
}

// An error naming the first row whose foreign key points nowhere.
check_foreign_keys :: (db: Sqlite_Db) -> Sqlite_Error {
    Violation :: struct { table_name: string; row: Sqlite_Value; parent: string; }
    rows, err := query_all(db, Violation, "SELECT \"table\" AS table_name, rowid AS row, parent FROM pragma_foreign_key_check",, temp);
    if err.kind return err;
    if !rows.count return .{};
    first := rows[0];
    return orm_error(.CONSTRAINT, tprint("% row(s) break a foreign key, the first in table % (rowid %) pointing at %. Nothing was changed", rows.count, first.table_name, first.row.integer, first.parent));
}
