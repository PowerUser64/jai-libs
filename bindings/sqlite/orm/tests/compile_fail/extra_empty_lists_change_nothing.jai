// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_empty_lists_change_nothing.jai:7:25: error[metaprogram-report]: no such column: emial")
#load "../fail_support/migrations.jai";
SCHEMA :: Type.[Org, User];
checked :: #bake_arguments fetch_checked(schema = SCHEMA, migrations = .[], functions = .[]);
Good_Row :: struct { email: string; n: int; }
main :: () {
    db: Sqlite_Db; r := checked(db, Good_Row, "select emial, age as n from users");
}
