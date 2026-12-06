// test: compile_fail("partial_of_partial.jai:6:18: error[call-mismatch]: in call to `select`: #modify rejected the arguments to `select`: A Partial of a Partial isn't supported")
#load "../fail_support/models.jai";
A :: Partial(User, "id, email");
B :: Partial(A, "id");
main :: () {
    db: Db; r := select(db, B);
}
