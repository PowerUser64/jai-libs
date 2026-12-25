// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_check_migrations_without_the_functions.jai:3:6: error[metaprogram-report]: migration 0002_loud.sql: no such function: x_shout")
#load "../fail_support/migrations.jai";
#run check_migrations(NOTE_SCHEMA, INDEXED);
main :: () {}
