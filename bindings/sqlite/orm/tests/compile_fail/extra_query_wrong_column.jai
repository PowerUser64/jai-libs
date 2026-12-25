// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_query_wrong_column.jai:5:10: error[metaprogram-report]: no such column: body")
#load "../fail_support/migrations.jai";
main :: () {
    db: Sqlite_Db; words := "a";
    r := query(db, Hit, "select rowid as id, body from x_search where x_search match %words", migrations = MIGRATIONS);
}
