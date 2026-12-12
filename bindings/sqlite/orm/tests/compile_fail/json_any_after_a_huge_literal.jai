// test: compile_fail("SQLite has no integers of 2^63 or more, so `it.data.size` can't be compared with one")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    
    n, err := count(db, Holder, #code 0xffff_ffff_ffff_ffff == it.data.size);
}
