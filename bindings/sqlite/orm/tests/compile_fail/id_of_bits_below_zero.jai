// test: compile_fail("is below zero, and")
#load "../fail_support/stored.jai";
Wide :: struct @table(wides) { id: u64; @primary_key @u64_bits }
Pointer :: struct @table(pointers) { id: s64; @primary_key key: Orm_Id(Wide); n: s64; v: struct { key: Orm_Id(Wide); }; @json }
main :: () {
    db: Sqlite_Db;
    n, err := count(db, Pointer, #code it.key == -1);
}
