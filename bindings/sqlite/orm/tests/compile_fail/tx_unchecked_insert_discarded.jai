// test: compile_fail("tx_unchecked_insert_discarded.jai:6:29: error[metaprogram-report]: `unchecked_write(insert(...))` drops the row `insert` returns, which is yours to free. Keep it, `kept := unchecked_write(insert(...)); defer free_row(*kept);`, or use `insert_id`, which returns no row.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        _ = unchecked_write(insert(db, User.{}));
    }
}
