// test: compile_fail("tx_kind_in_ifx_arms_never_read.jai:6:25: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `k`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        k := ifx c then update(db, User.{}).kind else update(db, User.{}).kind;
    }
}
