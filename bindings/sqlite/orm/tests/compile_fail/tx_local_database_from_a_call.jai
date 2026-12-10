// test: compile_fail("tx_local_database_from_a_call.jai:6:45: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        local := open_database(":memory:"); insert_id(local, User.{});
    }
}
