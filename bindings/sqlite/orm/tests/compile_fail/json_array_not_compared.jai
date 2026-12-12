// test: compile_fail("error[metaprogram-report]: `prefs.sizes[0]` is a [] s64, which a filter cannot compare")
#load "../fail_support/models.jai";
#import "Hash_Table";
Prefs :: struct { limits: Table(string, int); sizes: [] [] int; }
Holder :: struct { id: s64; @primary_key prefs: Prefs; @json }
main :: () {
    name := "cpu";
    db: Sqlite_Db; n, err := count(db, Holder, #code it.prefs.sizes[0] == 1);
}
