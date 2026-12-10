// test: compile_fail("tx_bare_insert_or_ignore.jai:6:9: error[metaprogram-report]: `insert_or_ignore` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        insert_or_ignore(db, User.[.{}]);
    }
}
