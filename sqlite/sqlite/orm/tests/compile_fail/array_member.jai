// test: compile_fail("array_member.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.list: [] s64 has no SQL form")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key list: [] int; }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
