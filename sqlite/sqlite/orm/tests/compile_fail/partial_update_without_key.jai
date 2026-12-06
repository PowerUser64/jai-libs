// test: compile_fail("partial_update_without_key.jai:5:19: error[call-mismatch]: in call to `update`: #modify rejected the arguments to `update`: Partial(T=User, fields=\"email\") has no key member")
#load "../fail_support/models.jai";
A :: Partial(User, "email");
main :: () {
    db: Db; a: A; update(db, a);
}
