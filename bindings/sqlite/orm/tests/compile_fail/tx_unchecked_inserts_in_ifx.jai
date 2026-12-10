// test: compile_fail("tx_unchecked_inserts_in_ifx.jai:6:36: error[metaprogram-report]: `unchecked_write(insert(...))` drops the row `insert` returns, which is yours to free.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        ifx c then unchecked_write(insert(db, User.{})) else unchecked_write(insert(db, User.{}));
    }
}
