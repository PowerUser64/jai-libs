// test: compile_fail("tx_error_replaced_by_a_plain_assignment.jai:6:17: error[metaprogram-report]: `insert_id` in a `for transaction` body: its error in `e` is replaced before anything looks at it.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        _, e := insert_id(db, User.{}); e = .{}; if e.kind break;
    }
}
