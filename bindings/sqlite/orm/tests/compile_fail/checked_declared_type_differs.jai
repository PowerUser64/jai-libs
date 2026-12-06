// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("checked_declared_type_differs.jai:8:25: error[metaprogram-report]: the result column 'n' is declared TEXT, and Good_Row.n is stored as INTEGER")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
checked :: #bake_arguments fetch_checked(schema = SCHEMA);
Good_Row :: struct { email: string; n: int; }
Bad_Row :: struct { email: string; total: int; }
main :: () {
    db: Sqlite_Db; r := checked(db, Good_Row, "select email, email as n from users");
}
