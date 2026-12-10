// test: compile_fail("tx_alias.jai:7:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
short :: insert_id;
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        short(db, User.{});
    }
}
