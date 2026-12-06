// test: compile_fail("unknown_local.jai:4:53: error[metaprogram-report]: Unknown name `mim` in this filter")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.age > mim);
}
