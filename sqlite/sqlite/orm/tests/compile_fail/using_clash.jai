// test: compile_fail("using_clash.jai:6:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.s.x")
#load "../fail_support/models.jai";
S :: struct { x: int; }
Bad :: struct { using s: S; x: int; id: s64; @primary_key }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
