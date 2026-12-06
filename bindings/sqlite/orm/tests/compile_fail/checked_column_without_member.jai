// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("checked_column_without_member.jai:8:25: error[metaprogram-report]: the result column 'n' has no member in Bad_Row")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
checked :: #bake_arguments fetch_checked(schema = SCHEMA);
Good_Row :: struct { email: string; n: int; }
Bad_Row :: struct { email: string; total: int; }
main :: () {
    db: Sqlite_Db; r := checked(db, Bad_Row, "select email, age as n from users");
}
