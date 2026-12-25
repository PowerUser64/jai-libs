// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_fts5_wrong_column.jai:4:25: error[metaprogram-report]: no such column: body")
#load "../fail_support/migrations.jai";
main :: () {
    db: Sqlite_Db; r := from_migrations(db, Hit, "select rowid as id, body from x_search where x_search match ?", "a");
}
