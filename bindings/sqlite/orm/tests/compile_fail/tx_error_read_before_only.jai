// test: compile_fail("tx_error_read_before_only.jai:6:50: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e: Sqlite_Error; if e.kind break; _, e = insert_id(db, User.{});
    }
}
