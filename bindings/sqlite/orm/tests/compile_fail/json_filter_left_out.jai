// test: compile_fail("json_filter_left_out.jai:8:54: error[metaprogram-report]: Prefs.secret is left out by its @json note, so it isn't stored")
#load "../fail_support/models.jai";
Prefs :: struct {
    secret: int; @json(skip)
}
Holder :: struct { id: s64; @primary_key prefs: Prefs; @json }
main :: () {
    db: Sqlite_Db; n, err := count(db, Holder, #code it.prefs.secret == 1);
}
