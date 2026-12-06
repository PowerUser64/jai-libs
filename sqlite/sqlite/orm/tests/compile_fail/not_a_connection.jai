// test: compile_fail("not_a_connection.jai:4:5: error[call-mismatch]: in call to `insert`: #modify rejected the arguments to `insert`: the first argument must be a Sqlite_Db or an Orm_Database")
#load "../fail_support/models.jai";
main :: () {
    insert(42, Org.{name = "x"});
}
