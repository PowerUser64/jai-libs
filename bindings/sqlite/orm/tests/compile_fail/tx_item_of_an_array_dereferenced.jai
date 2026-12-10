// test: compile_fail("tx_item_of_an_array_dereferenced.jai:6:29: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; shards: [2] Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        for * shard: shards insert_id(shard.*, User.{});
    }
}
