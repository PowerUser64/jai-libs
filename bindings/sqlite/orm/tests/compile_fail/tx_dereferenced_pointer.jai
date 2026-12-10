// test: compile_fail("tx_dereferenced_pointer.jai:7:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        p := *db;
        insert_id(p.*, User.{});
    }
}
