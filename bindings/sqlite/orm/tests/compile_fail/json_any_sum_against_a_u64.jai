// test: compile_fail("comes from an Orm_Json, which may hold a text")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    big: u64 = 5;
    n, err := count(db, Holder, #code it.data.size + 1 == big);
}
