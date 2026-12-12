// test: compile_fail("json_union.jai:7:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.prefs[].value: @json can't store a union, since nothing says which member is live")
#load "../fail_support/models.jai";
Value :: union { number: int; text: string; }
Setting :: struct { name: string; value: Value; }
Bad :: struct { id: s64; @primary_key prefs: [] Setting; @json }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
