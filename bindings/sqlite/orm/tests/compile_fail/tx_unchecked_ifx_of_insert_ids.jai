// test: compile_fail("tx_unchecked_ifx_of_insert_ids.jai:7:9: error[call-mismatch]: in call to `unchecked_write`: could not infer polymorphic type `$T`")
#load "../fail_support/models.jai";
// Excused, so the compiler's own error is the one shown: an `ifx` can't take two results.
main :: () {
    db: Sqlite_Db; err: Sqlite_Error; c := true;
    for transaction(db, *err) {
        unchecked_write(ifx c then insert_id(db, User.{}) else insert_id(db, User.{}));
    }
}
