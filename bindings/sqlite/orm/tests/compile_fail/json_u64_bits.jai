// test: compile_fail("`it.prefs.big` is a u64 inside JSON, and SQLite has no integers of 2^63 or more, so it would count wrongly with one")
#load "../fail_support/models.jai";
TOP :: 0x8000_0000_0000_0000;
Holder :: struct { id: s64; @primary_key prefs: struct { big: u64; n: s64; }; @json
                   data: Orm_Json; @json }
main :: () {
    db: Sqlite_Db;
    n, err := count(db, Holder, #code (it.prefs.big & 2) == 2);
}
