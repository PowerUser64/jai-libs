// test: compile_fail("two_keys.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad: a model needs exactly one @primary_key, and this has 2")
#load "../fail_support/models.jai";
Bad :: struct { a: s64; @primary_key b: s64; @primary_key }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
