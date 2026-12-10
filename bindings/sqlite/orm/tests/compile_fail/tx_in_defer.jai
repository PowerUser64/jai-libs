// test: compile_fail("tx_in_defer.jai:6:15: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        defer update(db, User.{});
    }
}
