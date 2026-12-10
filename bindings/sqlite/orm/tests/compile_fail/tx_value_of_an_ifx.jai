// test: compile_fail("tx_value_of_an_ifx.jai:6:26: error[metaprogram-report]: `insert_id` in a `for transaction` body: this uses its value and drops its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        x := (ifx c then insert_id(db, User.{}) else insert_id(db, User.{})).value;
    }
}
