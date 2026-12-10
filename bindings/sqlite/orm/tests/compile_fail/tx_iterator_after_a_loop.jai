// test: compile_fail("tx_iterator_after_a_loop.jai:7:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; items: [2] int;
    for transaction(db, *err) {
        for items print("%\n", it);
        insert_id(it, User.{});
    }
}
