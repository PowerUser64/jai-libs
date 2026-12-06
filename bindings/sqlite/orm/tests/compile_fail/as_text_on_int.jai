// test: compile_fail("as_text_on_int.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.o: @as_text needs an enum member")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key o: int; @as_text }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
