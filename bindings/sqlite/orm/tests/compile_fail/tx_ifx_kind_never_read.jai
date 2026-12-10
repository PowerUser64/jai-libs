// test: compile_fail("tx_ifx_kind_never_read.jai:6:26: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `k`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        k := (ifx c then update(db, User.{}) else update(db, User.{})).kind;
    }
}
