// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("checked_too_many_arguments.jai:8:25: error[metaprogram-report]: this SQL takes 0 parameters, and the call passes 2")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
checked :: #bake_arguments fetch_checked(schema = SCHEMA);
Good_Row :: struct { email: string; n: int; }
Bad_Row :: struct { email: string; total: int; }
main :: () {
    db: Sqlite_Db; r := checked(db, Good_Row, "select email, age as n from users", 1, 2);
}
