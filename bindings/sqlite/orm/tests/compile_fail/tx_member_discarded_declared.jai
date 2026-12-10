// test: compile_fail("tx_member_discarded_declared.jai:6:14: error[metaprogram-report]: `update` in a `for transaction` body: `_` throws its error away.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        _ := update(db, User.{}).kind;
    }
}
