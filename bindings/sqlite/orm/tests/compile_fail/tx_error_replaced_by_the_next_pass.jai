// test: compile_fail("tx_error_replaced_by_the_next_pass.jai:6:44: error[metaprogram-report]: `insert_id` in a `for transaction` body: the next pass of the loop replaces its error in `e` before anything looks at it.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        e: Sqlite_Error; for 1..3 { _, e = insert_id(db, User.{}); } if e.kind break;
    }
}
