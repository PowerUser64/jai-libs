// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_what_code_makes_is_missing.jai:6:25: error[metaprogram-report]: no such table: x_tags. (migration 0002_fill.sql holds no SQL: what code run with it makes isn't there while compiling, and such SQL has to go through fetch)")
#load "../fail_support/migrations.jai";
BY_CODE :: Orm_Migration.[.{1, "0001_a.sql", "CREATE TABLE x_a (a INTEGER);"}, .{2, "0002_fill.sql", "-- Made by fill_tags, in the program.\n"}];
Tag :: struct { tag: string; }
main :: () {
    db: Sqlite_Db; r := fetch_checked(db, NOTE_SCHEMA, Tag, "select tag from x_tags", migrations = BY_CODE);
}
