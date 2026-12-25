// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("extra_function_arguments_below_any.jai:3:6: error[metaprogram-report]: the function x_shout takes -2 arguments in the list: -1 means any number")
#load "../fail_support/migrations.jai";
#run check_sql(NOTE_SCHEMA, "select id from x_notes", functions = Orm_Function.[.{"x_shout", -2}]);
main :: () {}
