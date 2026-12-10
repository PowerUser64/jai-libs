// test: compile_fail("tx_error_replaced_from_an_outer_block.jai:6:48: error[metaprogram-report]: `insert_id` in a `for transaction` body: its error in `e` is replaced before anything looks at it.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e: Sqlite_Error; if db.handle { _, e = insert_id(db, User.{}); } _, e = insert_id(db, User.{}); if e.kind break;
    }
}
