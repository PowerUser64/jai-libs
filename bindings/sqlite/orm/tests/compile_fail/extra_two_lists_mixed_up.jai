// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_two_lists_mixed_up.jai:10:10: error[metaprogram-report]: no such table: x_first")
#load "../fail_support/migrations.jai";
FIRST  :: Orm_Migration.[.{1, "0001_a.sql", "CREATE TABLE x_first (a INTEGER NOT NULL);"}];
SECOND :: Orm_Migration.[.{1, "0001_b.sql", "CREATE TABLE x_second (b INTEGER NOT NULL);"}];
by_first  :: #bake_arguments fetch_checked(schema = NOTE_SCHEMA, migrations = FIRST);
by_second :: #bake_arguments fetch_checked(schema = NOTE_SCHEMA, migrations = SECOND);
A :: struct { a: int; }
main :: () {
    db: Sqlite_Db; a := by_first(db, A, "select a from x_first");
    b := by_second(db, A, "select a from x_first");
}
