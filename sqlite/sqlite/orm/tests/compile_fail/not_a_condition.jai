// test: compile_fail("not_a_condition.jai:4:44: error[metaprogram-report]: A filter must be true or false")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.age + 1);
}
