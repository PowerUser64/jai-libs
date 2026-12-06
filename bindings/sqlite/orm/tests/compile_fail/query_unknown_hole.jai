// test: compile_fail("query_unknown_hole.jai:5:78: error[unknown-identifier]: unknown identifier `nope")
#load "../fail_support/models.jai";
Row :: struct { email: string; }
main :: () {
    db: Sqlite_Db; r := query(db, Row, "select email from users where age > %nope");
}
