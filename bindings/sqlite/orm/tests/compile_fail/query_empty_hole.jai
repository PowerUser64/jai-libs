// test: compile_fail("error[metaprogram-report]: sqlite/orm.query: an empty hole")
#load "../fail_support/models.jai";
Row :: struct { email: string; }
main :: () {
    db: Sqlite_Db; r := query(db, Row, "select email from users where age > %( )");
}
