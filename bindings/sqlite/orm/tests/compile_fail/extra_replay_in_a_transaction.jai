// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_replay_in_a_transaction.jai:4:6: error[metaprogram-report]: migration 0001_a.sql, replayed for this check: cannot start a transaction within a transaction")
#load "../fail_support/migrations.jai";
OWN :: Orm_Migration.[.{1, "0001_a.sql", "BEGIN; CREATE TABLE x_a (a INTEGER); COMMIT;"}];
#run check_sql(NOTE_SCHEMA, "select a from x_a", migrations = OWN);
main :: () {}
