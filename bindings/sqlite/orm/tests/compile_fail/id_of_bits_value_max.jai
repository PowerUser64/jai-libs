// test: compile_fail("is a u64 stored as its bits")
#load "../fail_support/stored.jai";
Wide :: struct @table(wides) { id: u64; @primary_key @u64_bits }
Pointer :: struct @table(pointers) { id: s64; @primary_key n: s64;
    v: struct { key: Orm_Id(Wide); keys: [2] Orm_Id(Wide); maybe: Orm_Nullable(Orm_Id(Wide)); inner: struct { key: Orm_Id(Wide); }; }; @json }
main :: () {
    db: Sqlite_Db;
    n, err := select_value(db, s64, Pointer, #code max(it.v.key.value));
}
