// test: compile_fail("tx_item_of_an_array_by_pointer.jai:6:29: error[metaprogram-report]: `update` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    odb: Orm_Database; shards: [2] Orm_Database; err: Sqlite_Error;
    for transaction(odb, *err) {
        for * shard: shards update(shard, User.{});
    }
}
