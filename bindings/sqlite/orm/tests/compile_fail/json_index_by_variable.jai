// test: compile_fail("error[metaprogram-report]: `name` has to be a number or a text written here. For anything else")
#load "../fail_support/models.jai";
#import "Hash_Table";
Prefs :: struct { limits: Table(string, int); sizes: [] [] int; }
Holder :: struct { id: s64; @primary_key prefs: Prefs; @json }
main :: () {
    name := "cpu";
    db: Sqlite_Db; n, err := count(db, Holder, #code it.prefs.limits[name] > 3);
}
