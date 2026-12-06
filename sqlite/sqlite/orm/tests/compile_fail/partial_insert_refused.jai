// test: compile_fail("partial_insert_refused.jai:5:19: error[call-mismatch]: in call to `insert`: #modify rejected the arguments to `insert`: A Partial is for reading and updating")
#load "../fail_support/models.jai";
A :: Partial(User, "id, email");
main :: () {
    db: Db; a: A; insert(db, a);
}
