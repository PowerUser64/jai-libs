// test: compile_fail("float32_parameter.jai:4:73: error[metaprogram-report]: `f` is a float32")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; f := 0.1; rows := select(db, User, #code it.score == f);
}
