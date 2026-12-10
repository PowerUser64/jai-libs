// test: compile_fail("tx_using_a_holder.jai:8:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
Holder :: struct { db: Sqlite_Db; }
main :: () {
    h: Holder; err: Sqlite_Error;
    for transaction(h.db, *err) {
        using h;
        insert_id(db, User.{});
    }
}
