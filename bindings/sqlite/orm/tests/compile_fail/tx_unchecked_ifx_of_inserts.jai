// test: compile_fail("tx_unchecked_ifx_of_inserts.jai:6:36: error[metaprogram-report]: `unchecked_write(insert(...))` drops the row `insert` returns, which is yours to free.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        unchecked_write(ifx c then insert(db, User.{}) else insert(db, User.{}));
    }
}
