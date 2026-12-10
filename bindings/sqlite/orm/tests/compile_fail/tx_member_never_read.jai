// test: compile_fail("tx_member_never_read.jai:6:14: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error in `k`.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        k := update(db, User.{}).kind;
    }
}
