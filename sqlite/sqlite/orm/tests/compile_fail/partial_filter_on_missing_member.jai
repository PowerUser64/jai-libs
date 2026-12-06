// test: compile_fail("partial_filter_on_missing_member.jai:5:45: error[metaprogram-report]: Orm_Partial has no column `age`")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () {
    db: Sqlite_Db; r := select(db, A, #code it.age > 1);
}
