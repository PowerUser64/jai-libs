// test: compile_fail("tx_ifx_as_the_database.jai:6:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; other: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        insert_id(ifx c then db else other, User.{});
    }
}
