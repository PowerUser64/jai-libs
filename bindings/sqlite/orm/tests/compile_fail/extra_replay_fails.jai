// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_replay_fails.jai:6:25: error[metaprogram-report]: migration 0002_b.sql, replayed for this check: near \"CREAT\": syntax error")
#load "../fail_support/migrations.jai";
BROKEN :: Orm_Migration.[.{1, "0001_a.sql", "CREATE TABLE x_a (a INTEGER);"}, .{2, "0002_b.sql", "CREATE TABLE x_b (b INTEGER); CREAT INDEX x_b_b ON x_b(b);"}];
A :: struct { a: int; }
main :: () {
    db: Sqlite_Db; r := fetch_checked(db, NOTE_SCHEMA, A, "select a from x_a", migrations = BROKEN);
}
