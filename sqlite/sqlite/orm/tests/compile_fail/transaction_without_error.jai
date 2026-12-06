// test: compile_fail("transaction_without_error.jai:4:17: error[argument-count]: in call to `transaction`: missing argument")
#load "../fail_support/models.jai";
main :: () {
    db: Db; for transaction(db) print("%", it);
}
