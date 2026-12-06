// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migration_replay_fails.jai:5:6: error[metaprogram-report]: migration 1.sql: near \"tabel\": syntax error")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org];
LIST :: Orm_Migration.[.{1, "1.sql", "create tabel orgs(id)"}];
#run check_migrations(SCHEMA, LIST);
main :: () {
}
