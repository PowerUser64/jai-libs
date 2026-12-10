// test: compile_fail("tx_local_from_ifx_of_pointers.jai:7:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    a: Orm_Database; b: Orm_Database; err: Sqlite_Error; c := true;
    for transaction(a, *err) {
        target := ifx c then *a else *b;
        insert_id(target, User.{});
    }
}
