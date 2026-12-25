// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_replay_of_refused_options.jai:4:6: error[metaprogram-report]: migration 0001_a.sql, replayed for this check: migrate refuses it: the line `-- orm: foreign-keys-of` has the unknown option `foreign-keys-of`")
#load "../fail_support/migrations.jai";
ODD :: Orm_Migration.[.{1, "0001_a.sql", "-- orm: foreign-keys-of\nCREATE TABLE x_a (a INTEGER);"}];
#run check_sql(NOTE_SCHEMA, "select a from x_a", migrations = ODD);
main :: () {}
