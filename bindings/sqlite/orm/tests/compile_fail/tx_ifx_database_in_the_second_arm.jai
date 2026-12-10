// test: compile_fail("tx_ifx_database_in_the_second_arm.jai:8:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
two :: (db: Sqlite_Db) -> Sqlite_Db, bool { return db, true; }
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        other, ok := two(db);
        insert_id(ifx c then other else db, User.{});
    }
}
