// test: compile_fail("User.id is s64, and this key is a string")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; find(db, User, "abc");
}
