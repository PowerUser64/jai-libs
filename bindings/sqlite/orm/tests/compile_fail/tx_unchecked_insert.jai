// test: compile_fail("tx_unchecked_insert.jai:6:25: error[metaprogram-report]: `unchecked_write(insert(...))` drops the row `insert` returns, which is yours to free.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        unchecked_write(insert(db, User.{}));
    }
}
