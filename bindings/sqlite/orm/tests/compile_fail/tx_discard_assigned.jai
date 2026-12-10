// test: compile_fail("tx_discard_assigned.jai:6:33: error[metaprogram-report]: `insert_id` in a `for transaction` body: `_` throws its error away.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        x: Orm_Id(User); x, _ = insert_id(db, User.{});
    }
}
