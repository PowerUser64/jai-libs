// test: compile_fail("tx_in_inner_transaction.jai:6:60: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        inner: Sqlite_Error; for transaction(db, *inner) { insert_id(db, User.{}); }
    }
}
