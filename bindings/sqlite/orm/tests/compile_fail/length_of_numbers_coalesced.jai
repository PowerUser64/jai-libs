// test: compile_fail("SQLite would count its bytes, not its items")
#load "../fail_support/stored.jai";
main :: () { db: Sqlite_Db; y: [3] s32; n, err := count(db, Holder, #code length(coalesce(it.sizes, y)) == 3); }
