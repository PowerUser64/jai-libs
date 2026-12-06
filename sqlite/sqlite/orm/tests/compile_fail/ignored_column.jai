// test: compile_fail("ignored_column.jai:4:51: error[metaprogram-report]: User.cache is @ignore")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.cache == "x");
}
