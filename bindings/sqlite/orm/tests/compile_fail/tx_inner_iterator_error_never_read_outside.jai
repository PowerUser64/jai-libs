// test: compile_fail("tx_inner_iterator_error_never_read_outside.jai:7:48: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e: Sqlite_Error;
        for inner: transaction(db, *err) { e = update(inner, User.{}); }
    }
}
