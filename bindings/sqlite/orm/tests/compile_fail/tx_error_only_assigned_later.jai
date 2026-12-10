// test: compile_fail("tx_error_only_assigned_later.jai:6:17: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error in `e`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        _, e := insert_id(db, User.{}); if db.handle { e = .{}; }
    }
}
