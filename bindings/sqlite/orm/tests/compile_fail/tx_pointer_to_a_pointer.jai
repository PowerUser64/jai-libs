// test: compile_fail("tx_pointer_to_a_pointer.jai:8:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
main :: () {
    odb: Orm_Database; err: Sqlite_Error;
    for transaction(odb, *err) {
        p := *odb;
        pp := *p;
        insert_id(pp.*, User.{});
    }
}
