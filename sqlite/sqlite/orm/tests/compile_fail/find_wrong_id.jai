// test: compile_fail("This key is an Id(Post), and User is what was asked for")
#load "../fail_support/models.jai";
main :: () {
    db: Db; post: Id(Post); find(db, User, post);
}
