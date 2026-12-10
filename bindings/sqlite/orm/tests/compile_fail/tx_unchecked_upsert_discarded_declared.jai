// test: compile_fail("tx_unchecked_upsert_discarded_declared.jai:6:30: error[metaprogram-report]: `unchecked_write(upsert(...))` drops the row `upsert` returns, which is yours to free.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        _ := unchecked_write(upsert(db, User.{}, #code it.email));
    }
}
