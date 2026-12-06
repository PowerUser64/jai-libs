// test: compile_fail("wrong_table_id.jai:4:78: error[metaprogram-report]: `p` is a Orm_Id(Target=Post), which cannot be compared with `org` (Orm_Id(Target=Org))")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; p: Orm_Id(Post); rows := select(db, User, #code it.org == p);
}
