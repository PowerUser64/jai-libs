// test: compile_fail("tx_value_passed_as_argument.jai:6:20: error[metaprogram-report]: `insert_id` in a `for transaction` body: this uses its value and drops its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; odb: Orm_Database; err: Sqlite_Error; plan: Schema_Plan;
    for transaction(db, *err) {
        print("%", insert_id(db, User.{}));
    }
}
