// test: compile_fail("assignment_in_filter.jai:4:51: error[metaprogram-report]: `=` assigns. In a filter, use ==")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age = 3);
}
