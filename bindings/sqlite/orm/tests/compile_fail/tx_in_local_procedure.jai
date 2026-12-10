// test: compile_fail("tx_in_local_procedure.jai:6:36: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        local :: (db: Sqlite_Db) { update(db, User.{}); }
    }
}
