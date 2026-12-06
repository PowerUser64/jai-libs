// test: compile_fail("partial_of_partial.jai:6:25: error[call-mismatch]: in call to `select`: #modify rejected the arguments to `select`: A Orm_Partial of an Orm_Partial isn't supported")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
B :: Orm_Partial(A, "id");
main :: () {
    db: Sqlite_Db; r := select(db, B);
}
