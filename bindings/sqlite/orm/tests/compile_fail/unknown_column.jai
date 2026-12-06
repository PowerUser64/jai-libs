// test: compile_fail("unknown_column.jai:4:51: error[metaprogram-report]: User has no column `agee`. Did you mean `age`?")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.agee > 3);
}
