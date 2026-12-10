// test: compile_fail("tx_ifx_kind_discarded.jai:6:25: error[metaprogram-report]: `update` in a `for transaction` body: `_` throws its error away.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        _ = (ifx c then update(db, User.{}) else update(db, User.{})).kind;
    }
}
