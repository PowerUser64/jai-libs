// test: compile_fail("delete_where_without_filter.jai:4:25: error[call-mismatch]: in call to `delete_where`: missing argument")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; n := delete_where(db, User);
}
