// test: compile_fail("load_many_wrong_key_type.jai:4:59: error[metaprogram-report]: `it.title` is not an Id(User)")
#load "../fail_support/models.jai";
main :: () {
    db: Db; u: [] User; l := load_many(db, u, Post, #code it.title);
}
