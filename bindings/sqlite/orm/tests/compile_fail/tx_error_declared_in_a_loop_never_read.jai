// test: compile_fail("tx_error_declared_in_a_loop_never_read.jai:6:28: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        for 1..3 { _, e := insert_id(db, User.{}); }
    }
}
