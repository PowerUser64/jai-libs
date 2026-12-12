// test: compile_fail("256 doesn't fit in Byte.b, a u8")
#load "../fail_support/models.jai";
Byte :: struct { id: s64; @primary_key b: u8; }
main :: () { db: Sqlite_Db; n, err := update_where(db, Byte, #code it.b = 256, #code it.id == 1); }
