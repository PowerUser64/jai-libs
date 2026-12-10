// test: compile_fail("tx_bare_insert_id.jai:6:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error. If it fails, the rest still commits. Check it: `value, e := insert_id(...); if e.kind { err = e; break; }`. If a failure here really doesn't matter, say so: `unchecked_write(insert_id(...))`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        insert_id(db, User.{});
    }
}
