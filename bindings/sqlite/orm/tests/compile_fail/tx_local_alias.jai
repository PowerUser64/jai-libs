// test: compile_fail("tx_local_alias.jai:6:26: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        short :: update; short(db, User.{});
    }
}
