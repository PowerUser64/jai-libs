// test: compile_fail("tx_iterator_inside_a_loop.jai:6:55: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        for inner: transaction(db, *err) { for 1..3 { insert_id(inner, User.{}); } }
    }
}
