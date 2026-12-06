// test: compile_fail("not_a_condition.jai:4:51: error[metaprogram-report]: A filter must be true or false")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age + 1);
}
