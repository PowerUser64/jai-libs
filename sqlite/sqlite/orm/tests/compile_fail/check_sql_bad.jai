// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("check_sql_bad.jai:4:6: error[metaprogram-report]: no such table: userz")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
#run check_sql(SCHEMA, "delete from userz");
main :: () {
}
