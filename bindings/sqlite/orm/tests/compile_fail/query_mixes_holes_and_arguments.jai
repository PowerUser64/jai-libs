// test: compile_fail("query_mixes_holes_and_arguments.jai:5:48: error[mix-inline-holes]")
#load "../fail_support/models.jai";
Row :: struct { email: string; }
main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, "select email from users where age > %n and id = ?", 2);
}
