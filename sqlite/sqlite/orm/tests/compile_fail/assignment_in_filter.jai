// test: compile_fail("assignment_in_filter.jai:4:44: error[metaprogram-report]: `=` assigns. In a filter, use ==")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.age = 3);
}
