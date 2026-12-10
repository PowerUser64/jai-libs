// test: compile_fail("tx_outer_error_replaced_by_the_next_pass.jai:6:29: error[metaprogram-report]: `insert_id` in a `for transaction` body: the next pass of the loop replaces its error in `err` before anything looks at it.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        for 1..3 { _, err = insert_id(db, User.{}); }
    }
}
