// test: compile_fail("default_disagrees.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.age: initializer is 21 but @default says 18")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key age: int = 21; @default(18) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
