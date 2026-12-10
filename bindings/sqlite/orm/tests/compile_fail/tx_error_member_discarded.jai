// test: compile_fail("tx_error_member_discarded.jai:6:14: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e := update(db, User.{}); _ = e.kind;
    }
}
