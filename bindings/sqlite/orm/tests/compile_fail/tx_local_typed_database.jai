// test: compile_fail("tx_local_typed_database.jai:6:27: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        local: Sqlite_Db; insert_id(local, User.{});
    }
}
