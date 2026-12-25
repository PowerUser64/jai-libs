// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("extra_function_not_in_the_list.jai:4:25: error[metaprogram-report]: no such function: x_whisper")
#load "../fail_support/migrations.jai";
main :: () {
    db: Sqlite_Db; r := from_migrations(db, Loud, "select x_whisper(title) as loud from x_notes");
}
