// test: compile_fail("`-1` is below zero, and this is compared with a u64 or written to one")
#load "../fail_support/models.jai";
Hashed :: struct { id: u64; @primary_key @u64_bits }
main :: () { db: Sqlite_Db; err := delete_by_id(db, Hashed, -1); }
