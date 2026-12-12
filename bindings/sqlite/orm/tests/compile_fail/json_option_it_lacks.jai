// test: compile_fail("json_option_it_lacks.jai:8:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.prefs: Prefs.price: the option `with` of @json isn't supported. On a member, the options are rename=")
#load "../fail_support/models.jai";
Prefs :: struct {
    price: int; @json(with=dollars)
}
Bad :: struct { id: s64; @primary_key prefs: Orm_Nullable(Prefs); @json }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
