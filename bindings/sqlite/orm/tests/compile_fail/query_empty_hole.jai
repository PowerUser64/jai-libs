// test: compile_fail("query_empty_hole.jai:5:77: error[inline-hole-empty]")
#load "../fail_support/models.jai";
Row :: struct { email: string; }
main :: () {
    db: Sqlite_Db; r := query(db, Row, "select email from users where age > %( )");
}
