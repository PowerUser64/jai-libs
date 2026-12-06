// test: compile_fail("not_a_condition_in_and.jai:4:44: error[metaprogram-report]: `it.age` is an integer, and AND needs true or false")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.age && it.score > 1);
}
