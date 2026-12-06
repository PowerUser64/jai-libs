// Explicit, forward-only migrations: numbered SQL files embedded at compile time, run in order, and recorded with a
// digest so that a changed file is noticed.

#scope_export

Migration :: struct {
    version: int;
    name: string;           // The file name.
    sql: string;
}

Migration_Status :: enum u8 {
    PENDING;        // Not run yet.
    APPLIED;        // Run, and the text still matches.
    MODIFIED;       // Run, and the text has changed since.
    MISSING;        // Recorded as run, but not in this program's list.
    OUT_OF_ORDER;   // Not run, though a later one has been.
}

Migration_State :: struct {
    version: int;
    name: string;
    status: Migration_Status;
}

// Reads `NNNN_name.sql` files from a folder relative to the calling file, at compile time, so nothing is needed on disk
// when the program runs. A bad name or a repeated number is a compile error.
//
//     MIGRATIONS :: #run load_migrations("db/migrations");
//     applied, err := migrate(db, MIGRATIONS);
load_migrations :: (folder: string, loc := #caller_location) -> [] Migration {
    directory := tprint("%/%", directory_of(loc.fully_pathed_filename), folder);

    files := file_list(directory);
    if !files.count {
        compiler_report(tprint("load_migrations: no files in %", directory), loc);
        return .[];
    }
    out: [..] Migration;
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
// Two connections can race: each takes the write lock and looks again, so a migration runs once. Set a busy timeout.
//
// The first line of a file can change how it runs:
//     -- orm: foreign-keys-off   Foreign keys are off around the transaction, and checked before commit. Use it for a
//                                table rebuild: with them on, dropping the old table deletes the child rows.
//     -- orm: no-transaction     Runs outside a transaction. If it fails, it may be left half done.
migrate :: (db: $D, migrations: [] Migration, allow_modified := false, allow_out_of_order := false) -> applied: int, Sqlite_Error
#modify { return orm_db_modify(D); } {
    applied, err := run_migrations(orm_db(db), migrations, allow_modified, allow_out_of_order);
    return applied, err;
}

// Where each migration stands, in version order, without changing anything but creating the ledger table. The array
// is in `context.allocator`; the names in it are from your list or temporary storage.
migration_status :: (db: $D, migrations: [] Migration) -> [] Migration_State, Sqlite_Error
#modify { return orm_db_modify(D); } {
    states, err := migration_states(orm_db(db), migrations);
    return states, err;
}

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

sort_migrations :: (list: [] Migration) {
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

first_line_says :: (sql: string, word: string) -> bool {
    line := sql;
    i := find_index_from_left(sql, #char "\n");
    if i >= 0 line = slice(sql, 0, i);
    return begins_with(line, "-- orm:") && contains(line, word);
}

Ledger_Row :: struct { version: int; name: string; digest: string; }

migration_states :: (db: Db, migrations: [] Migration) -> [] Migration_State, Sqlite_Error {
    out: [..] Migration_State;
    err := exec(db, LEDGER_SQL);
    if err.code return out, err;
    ledger: [] Ledger_Row;
    ledger, err = query_all(db, Ledger_Row, "SELECT version, name, digest FROM orm_migrations ORDER BY version");
    if err.code return out, err;

    highest := -1;
    for ledger if it.version > highest highest = it.version;
    for m: migrations {
        state: Migration_State;
        state.version = m.version;
        state.name = m.name;
        recorded: *Ledger_Row;
        for * ledger if it.version == m.version recorded = it;
        if recorded {
            state.status = ifx recorded.digest == migration_digest(m.sql) then Migration_Status.APPLIED else .MODIFIED;
        } else {
            state.status = ifx m.version < highest then Migration_Status.OUT_OF_ORDER else .PENDING;
        }
        array_add(*out, state);
    }
    for row: ledger {
        known := false;
        for migrations if it.version == row.version known = true;
        if !known array_add(*out, .{row.version, row.name, .MISSING});
    }
    return out, .{};
}

run_migrations :: (db: Db, migrations: [] Migration, allow_modified: bool, allow_out_of_order: bool) -> int, Sqlite_Error {
    if in_transaction(db) return 0, orm_error(.MISUSE, "migrate: a transaction is open. Migrations open their own");

    states, err := migration_states(db, migrations,, temp);
    if err.code return 0, err;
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

    applied := 0;
    for m: migrations {
        ran, failure := run_one_migration(db, m);
        if failure.code {
            out := failure;
            out.message = tprint("migration %: %", m.name, failure.message);
            return applied, out;
        }
        if ran applied += 1;
    }
    return applied, .{};
}

run_one_migration :: (db: Db, m: Migration) -> ran: bool, Sqlite_Error {
    if first_line_says(m.sql, "no-transaction") {
        already, err := query_value(db, int, "SELECT count(*) FROM orm_migrations WHERE version = ?", m.version);
        if err.code return false, err;
        if already return false, .{};
        err = exec(db, m.sql);
        if err.code return false, err;
        return true, record_migration(db, m);
    }

    foreign_keys_off := first_line_says(m.sql, "foreign-keys-off");
    restore_foreign_keys := false;
    if foreign_keys_off {
        // This does nothing inside a transaction, which is why it comes first, and why it is checked.
        was_on, err := query_value(db, int, "PRAGMA foreign_keys");
        if err.code return false, err;
        restore_foreign_keys = was_on != 0;
        err = exec(db, "PRAGMA foreign_keys = OFF");
        if err.code return false, err;
    }
    defer if restore_foreign_keys exec(db, "PRAGMA foreign_keys = ON");

    err := exec(db, "BEGIN IMMEDIATE");
    if err.code return false, err;
    defer if in_transaction(db) exec(db, "ROLLBACK");

    // Now that we hold the write lock, look again: another connection may have got here first.
    already:, err = query_value(db, int, "SELECT count(*) FROM orm_migrations WHERE version = ?", m.version);
    if err.code return false, err;
    if already return false, .{};

    err = exec(db, m.sql);
    if err.code return false, err;
    if foreign_keys_off {
        err = check_foreign_keys(db);
        if err.code return false, err;
    }
    err = record_migration(db, m);
    if err.code return false, err;
    err = exec(db, "COMMIT");
    if err.code return false, err;
    return true, .{};
}

record_migration :: (db: Db, m: Migration) -> Sqlite_Error {
    return exec(db, "INSERT INTO orm_migrations (version, name, digest) VALUES (?, ?, ?)", m.version, m.name, migration_digest(m.sql));
}

// An error naming the first row whose foreign key points nowhere.
check_foreign_keys :: (db: Db) -> Sqlite_Error {
    Violation :: struct { table_name: string; row: Sqlite_Value; parent: string; }
    rows, err := query_all(db, Violation, "SELECT \"table\" AS table_name, rowid AS row, parent FROM pragma_foreign_key_check");
    if err.code return err;
    if !rows.count return .{};
    first := rows[0];
    return orm_error(.CONSTRAINT, tprint("% row(s) break a foreign key, the first in table % (rowid %) pointing at %. Nothing was changed", rows.count, first.table_name, first.row.integer, first.parent));
}
