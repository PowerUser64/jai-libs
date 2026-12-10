// test: compile_fail("tx_value_kept_with_comma_list.jai:6:100: error[metaprogram-report]: `insert_id` in a `for transaction` body: this keeps its value and drops its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        n:, x := update_where(db, User, #code it.age = 1, #code it.id == 1); if x.kind break; y := insert_id(db, User.{});
    }
}
