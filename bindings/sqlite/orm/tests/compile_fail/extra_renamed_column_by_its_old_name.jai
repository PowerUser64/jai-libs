// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_renamed_column_by_its_old_name.jai:4:25: error[metaprogram-report]: no such column: writer")
#load "../fail_support/migrations.jai";
main :: () {
    db: Sqlite_Db; r := from_migrations(db, Note, "select id, title, writer as author from x_notes");
}
