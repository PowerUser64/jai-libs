// test: compile_fail("partial_insert_refused.jai:5:26: error[call-mismatch]: in call to `insert`: #modify rejected the arguments to `insert`: A Orm_Partial is for reading and updating")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () {
    db: Sqlite_Db; a: A; insert(db, a);
}
