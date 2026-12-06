// test: compile_fail("partial_typo.jai:5:18: error[call-mismatch]: in call to `select`: #modify rejected the arguments to `select`: Partial(User): User has no member `emial`")
#load "../fail_support/models.jai";
Contact :: Partial(User, "id, emial");
main :: () {
    db: Db; r := select(db, Contact);
}
