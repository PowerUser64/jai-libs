// test: compile_fail("`big` is a u64, and SQLite has no integers of 2^63 or more")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    big: u64 = 5; five := 5;
    n, err := count(db, Holder, #code coalesce(it.data.size, five) == big);
}
