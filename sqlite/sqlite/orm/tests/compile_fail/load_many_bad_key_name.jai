// test: compile_fail("load_many_bad_key_name.jai:4:58: error[metaprogram-report]: User has no column `nope`")
#load "../fail_support/models.jai";
main :: () {
    db: Db; o: [] Org; l := load_many(db, o, User, #code it.nope);
}
