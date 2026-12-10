// test: compile_fail("tx_named_iterator.jai:6:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for tx: transaction(db, *err) {
        insert_id(tx, User.{});
    }
}
