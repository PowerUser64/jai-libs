// test: compile_fail("`it.data.size` and `it.raw` can be u64")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    
    n, err := count(db, Holder, #code it.data.size == it.raw);
}
