// test: compile_fail("This key is an Orm_Id(Post), and User is what was asked for")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; post: Orm_Id(Post); find(db, User, post);
}
