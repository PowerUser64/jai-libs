// test: compile_fail("tx_bare_create_table.jai:6:9: error[metaprogram-report]: `create_table` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        create_table(db, User);
    }
}
