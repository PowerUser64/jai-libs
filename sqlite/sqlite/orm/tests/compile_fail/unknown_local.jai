// test: compile_fail("unknown_local.jai:4:60: error[metaprogram-report]: Unknown name `mim` in this filter")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age > mim);
}
