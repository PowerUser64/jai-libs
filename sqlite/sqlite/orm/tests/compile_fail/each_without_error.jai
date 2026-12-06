// test: compile_fail("each_without_error.jai:4:17: error[argument-count]: in call to `each`: missing argument")
#load "../fail_support/models.jai";
main :: () {
    db: Db; for each(db, User) print("%", it);
}
