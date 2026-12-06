// test: compile_fail("load_many_no_foreign_key.jai:4:30: error[metaprogram-report]: Post has no member of type Id(User)")
#load "../fail_support/models.jai";
main :: () {
    db: Db; u: [] User; l := load_many(db, u, Post);
}
