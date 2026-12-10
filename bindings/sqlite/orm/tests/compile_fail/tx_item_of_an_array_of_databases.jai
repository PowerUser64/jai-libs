// test: compile_fail("tx_item_of_an_array_of_databases.jai:6:20: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; shards: [2] Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        for shards insert_id(it, User.{});
    }
}
