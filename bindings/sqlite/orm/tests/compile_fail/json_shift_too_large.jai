// test: compile_fail("`1 << 63` is 9223372036854775808, and SQLite has no integers of 2^63 or more")
#load "../fail_support/models.jai";
TOP :: 0x8000_0000_0000_0000;
Holder :: struct { id: s64; @primary_key prefs: struct { big: u64; n: s64; }; @json
                   data: Orm_Json; @json }
main :: () {
    db: Sqlite_Db;
    n, err := count(db, Holder, #code it.prefs.n < 1 << 63);
}
