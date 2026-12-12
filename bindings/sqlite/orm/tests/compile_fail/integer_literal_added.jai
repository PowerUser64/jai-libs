// test: compile_fail("is 2^63 or more")
#load "../fail_support/models.jai";
Byte :: struct { id: s64; @primary_key b: u8; }
main :: () { db: Sqlite_Db; n, err := count(db, User, #code it.age + 0x8000_0000_0000_0000 > 1); }
