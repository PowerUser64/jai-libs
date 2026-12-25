// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_function_in_an_index_without_the_list.jai:3:6: error[metaprogram-report]: migration 0002_loud.sql, replayed for this check: no such function: x_shout")
#load "../fail_support/migrations.jai";
#run check_sql(NOTE_SCHEMA, "select id from x_notes", migrations = INDEXED);
main :: () {}
