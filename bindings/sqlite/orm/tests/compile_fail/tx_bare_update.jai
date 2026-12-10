// test: compile_fail("tx_bare_update.jai:6:9: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error. If it fails, the rest still commits. Check it: `e := update(...); if e.kind { err = e; break; }`. If a failure here really doesn't matter, say so: `unchecked_write(update(...))`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        update(db, User.{});
    }
}
