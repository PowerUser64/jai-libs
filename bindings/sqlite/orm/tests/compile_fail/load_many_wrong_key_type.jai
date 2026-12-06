// test: compile_fail("load_many_wrong_key_type.jai:4:66: error[metaprogram-report]: `it.title` is not an Orm_Id(User)")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; u: [] User; l := load_many(db, u, Post, #code it.title);
}
