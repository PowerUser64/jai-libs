// test: compile_fail("no_key.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad: a model needs exactly one @primary_key, and this has none")
#load "../fail_support/models.jai";
Bad :: struct { name: string; }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
