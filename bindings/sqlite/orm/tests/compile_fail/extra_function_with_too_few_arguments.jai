// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_function_with_too_few_arguments.jai:3:6: error[metaprogram-report]: wrong number of arguments to function x_shout()")
#load "../fail_support/migrations.jai";
#run check_sql(NOTE_SCHEMA, "update x_notes set title = x_shout()", functions = FUNCTIONS);
main :: () {}
