// test: compile_fail("tx_ifx_never_read.jai:6:33: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e := ifx db.handle then update(db, User.{}) else update(db, Org.{});
    }
}
