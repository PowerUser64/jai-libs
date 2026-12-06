// test: compile_fail("wrong_table_id.jai:4:67: error[metaprogram-report]: `p` is a Id(Target=Post), which cannot be compared with `org` (Id(Target=Org))")
#load "../fail_support/models.jai";
main :: () {
    db: Db; p: Id(Post); rows := select(db, User, #code it.org == p);
}
