// test: compile_fail("partial_typo.jai:5:25: error[call-mismatch]: in call to `select`: #modify rejected the arguments to `select`: Orm_Partial(User): User has no member `emial`")
#load "../fail_support/models.jai";
Contact :: Orm_Partial(User, "id, emial");
main :: () {
    db: Sqlite_Db; r := select(db, Contact);
}
