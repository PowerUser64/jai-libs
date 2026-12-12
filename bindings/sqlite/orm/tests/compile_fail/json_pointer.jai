// test: compile_fail("json_pointer.jai:6:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.prefs.next: @json can't store a pointer (*Prefs)")
#load "../fail_support/models.jai";
Prefs :: struct { size: int; next: *Prefs; }
Bad :: struct { id: s64; @primary_key prefs: Prefs; @json }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
