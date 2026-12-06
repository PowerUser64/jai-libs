// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("query_checked_bad_column.jai:6:33: error[metaprogram-report]: no such column: emial")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
Row :: struct { email: string; }
main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, "select emial from users where age > %n", schema = SCHEMA);
}
