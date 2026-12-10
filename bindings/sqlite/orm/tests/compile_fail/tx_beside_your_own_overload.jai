// test: compile_fail("tx_beside_your_own_overload.jai:7:9: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
update :: (state: *int, dt: float) {}
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        update(db, User.{});
    }
}
