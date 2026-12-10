// test: compile_fail("tx_bare_delete_where.jai:6:9: error[metaprogram-report]: `delete_where` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        delete_where(db, User, #code it.age > 1);
    }
}
