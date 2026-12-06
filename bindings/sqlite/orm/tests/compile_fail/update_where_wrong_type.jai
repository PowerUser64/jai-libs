// test: compile_fail("update_where_wrong_type.jai:4:54: error[metaprogram-report]: `it.age` is an integer and `\"x\"` is text, so they cannot be compared")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; n := update_where(db, User, #code it.age = "x", #code it.id == 1);
}
