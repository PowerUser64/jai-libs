// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_function_without_a_list.jai:3:6: error[metaprogram-report]: no such function: x_shout")
#load "../fail_support/migrations.jai";
#run check_sql(NOTE_SCHEMA, "select x_shout(title) from x_notes");
main :: () {}
