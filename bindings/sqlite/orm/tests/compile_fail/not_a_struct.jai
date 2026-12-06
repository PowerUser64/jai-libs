// test: compile_fail("not_a_struct.jai:4:20: error[call-mismatch]: in call to `insert`: #modify rejected the arguments to `insert`: s64 is not a struct, so it cannot be a model")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; insert(db, 42);
}
