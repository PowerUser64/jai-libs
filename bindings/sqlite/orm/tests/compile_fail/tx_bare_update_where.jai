// test: compile_fail("tx_bare_update_where.jai:6:9: error[metaprogram-report]: `update_where` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        update_where(db, User, #code it.age = 1, #code it.id == 1);
    }
}
