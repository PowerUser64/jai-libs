// test: compile_fail("partial_update_without_key.jai:5:26: error[call-mismatch]: in call to `update`: #modify rejected the arguments to `update`: Orm_Partial(T=User, fields=\"email\") has no key member")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "email");
main :: () {
    db: Sqlite_Db; a: A; update(db, a);
}
