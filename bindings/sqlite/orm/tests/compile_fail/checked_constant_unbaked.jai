// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("this SQL takes 1 parameter, and the call passes 2")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
checked :: #bake_arguments fetch_checked(schema = SCHEMA);
Row :: struct { email: string; }
BY_AGE :: "select email from users where age > ?";
main :: () { db: Sqlite_Db; rows, err := fetch_checked(db, SCHEMA, Row, BY_AGE, 1, 2); }
