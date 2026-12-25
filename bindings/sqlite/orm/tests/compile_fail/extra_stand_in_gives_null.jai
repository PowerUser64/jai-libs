// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_stand_in_gives_null.jai:4:6: error[metaprogram-report]: migration 0002_seed.sql, replayed for this check: NOT NULL constraint failed: x_seed.v")
#load "../fail_support/migrations.jai";
SEEDED :: Orm_Migration.[.{1, "0001_a.sql", "CREATE TABLE x_seed (v TEXT NOT NULL);"}, .{2, "0002_seed.sql", "INSERT INTO x_seed VALUES (x_shout('a'));"}];
#run check_sql(NOTE_SCHEMA, "select v from x_seed", migrations = SEEDED, functions = FUNCTIONS);
main :: () {}
