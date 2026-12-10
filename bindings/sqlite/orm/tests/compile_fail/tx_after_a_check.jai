// test: compile_fail("tx_after_a_check.jai:6:58: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        _, e := insert_id(db, User.{}); if e.kind break; insert_id(db, User.{});
    }
}
