// test: compile_fail("note_misspelled.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.id: unknown note @primay_key")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primay_key }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
