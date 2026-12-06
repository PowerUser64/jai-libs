// test: compile_fail("each_without_error.jai:4:24: error[argument-count]: in call to `each`: missing argument")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; for each(db, User) print("%", it);
}
