// test: compile_fail("unknown_column.jai:4:44: error[metaprogram-report]: User has no column `agee`. Did you mean `age`?")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.agee > 3);
}
