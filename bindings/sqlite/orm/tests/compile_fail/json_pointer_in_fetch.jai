// test: compile_fail("json_pointer_in_fetch.jai:5:35: error[call-mismatch]: in call to `fetch`: #modify rejected the arguments to `fetch`: Row.prefs[]: @json can't store a pointer (*s64)")
#load "../fail_support/models.jai";
Row :: struct { prefs: [] *int; @json }
main :: () {
    db: Sqlite_Db; rows, error := fetch(db, Row, "select prefs from t");
}
