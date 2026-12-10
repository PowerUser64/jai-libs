// test: compile_fail("tx_discard_after_comma_upsert.jai:6:17: error[metaprogram-report]: `upsert` in a `for transaction` body: `_` throws its error away.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        x, _ := upsert(db, User.{}, #code it.email);
    }
}
