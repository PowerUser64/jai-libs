// test: compile_fail("tx_discard_after_comma_update_all.jai:6:17: error[metaprogram-report]: `update_all` in a `for transaction` body: `_` throws its error away.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        x, _ := update_all(db, User, #code it.age = 1);
    }
}
