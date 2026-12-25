// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_function_with_too_many_arguments.jai:4:25: error[metaprogram-report]: wrong number of arguments to function x_shout()")
#load "../fail_support/migrations.jai";
main :: () {
    db: Sqlite_Db; r := from_migrations(db, Loud, "select x_shout(title, author) as loud from x_notes");
}
