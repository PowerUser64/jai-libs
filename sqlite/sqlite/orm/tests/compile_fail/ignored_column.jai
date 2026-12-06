// test: compile_fail("ignored_column.jai:4:44: error[metaprogram-report]: User.cache is @ignore")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.cache == "x");
}
