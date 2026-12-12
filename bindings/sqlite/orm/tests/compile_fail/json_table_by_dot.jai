// test: compile_fail("error[metaprogram-report]: Table(Key_Type=string, Value_Type=s64) is a table, so write its key in brackets")
#load "../fail_support/models.jai";
#import "Hash_Table";
Prefs :: struct { limits: Table(string, int); sizes: [] [] int; }
Holder :: struct { id: s64; @primary_key prefs: Prefs; @json }
main :: () {
    name := "cpu";
    db: Sqlite_Db; n, err := count(db, Holder, #code it.prefs.limits.cpu > 3);
}
