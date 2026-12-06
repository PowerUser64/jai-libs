// test: compile_fail("update_where_true.jai:4:65: error[metaprogram-report]: update_where with `true` would touch every row")
#load "../fail_support/models.jai";
main :: () {
    db: Db; n := update_where(db, User, #code it.age = 1, #code true);
}
