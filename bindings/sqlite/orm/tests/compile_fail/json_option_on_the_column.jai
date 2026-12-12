// test: compile_fail("json_option_on_the_column.jai:7:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.prefs: @json takes no options on a column. They go on the members of what it stores")
#load "../fail_support/models.jai";
Prefs :: struct { size: int; }
Bad :: struct { id: s64; @primary_key prefs: Prefs; @json(rename=settings)
}
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
