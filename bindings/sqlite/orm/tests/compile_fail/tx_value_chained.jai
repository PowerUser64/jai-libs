// test: compile_fail("tx_value_chained.jai:6:14: error[metaprogram-report]: `insert_id` in a `for transaction` body: this uses its value and drops its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        x := insert_id(db, User.{}).value;
    }
}
