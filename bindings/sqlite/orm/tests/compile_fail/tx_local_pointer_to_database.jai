// test: compile_fail("tx_local_pointer_to_database.jai:6:30: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        local: Orm_Database; insert_id(*local, User.{});
    }
}
