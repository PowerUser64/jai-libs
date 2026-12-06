// test: compile_fail("duplicate_column.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.a and Bad.b are both named \"b\" in SQL")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key a: int; @column(b) b: int; }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
