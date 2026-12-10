// test: compile_fail("partial_filter_on_a_column_not_in_the_table.jai:5:45: error[metaprogram-report]: User has no column `agee`. Did you mean `age`?")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () {
    db: Sqlite_Db; r := select(db, A, #code it.agee > 1);
}
