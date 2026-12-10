// test: compile_fail("partial_update_where_sets_only_its_members.jai:5:51: error[metaprogram-report]: Orm_Partial has no column `age`")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () {
    db: Sqlite_Db; n := update_where(db, A, #code it.age = 1, #code it.age > 2);
}
