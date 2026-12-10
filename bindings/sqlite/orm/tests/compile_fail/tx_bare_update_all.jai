// test: compile_fail("tx_bare_update_all.jai:6:9: error[metaprogram-report]: `update_all` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        update_all(db, User, #code it.age = 1);
    }
}
