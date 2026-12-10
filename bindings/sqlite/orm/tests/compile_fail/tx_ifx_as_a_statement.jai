// test: compile_fail("tx_ifx_as_a_statement.jai:6:28: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        ifx db.handle then update(db, User.{}) else update(db, Org.{});
    }
}
