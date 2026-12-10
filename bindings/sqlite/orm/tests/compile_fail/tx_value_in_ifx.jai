// test: compile_fail("tx_value_in_ifx.jai:6:33: error[metaprogram-report]: `insert_id` in a `for transaction` body: this keeps its value and drops its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        x := ifx db.handle then insert_id(db, User.{}) else insert_id(db, User.{});
    }
}
