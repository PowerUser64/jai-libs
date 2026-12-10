// test: compile_fail("tx_in_case.jai:6:38: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        if db.handle == { case null; insert_id(db, User.{}); }
    }
}
