// test: compile_fail("tx_unchecked_on_nothing.jai:7:25: error")
#load "../fail_support/models.jai";
nothing :: () {}
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        unchecked_write(nothing());
    }
}
