// test: compile_fail("T.n: SQLite integers are signed, so a u64 is stored as its bit pattern")
#import "Basic"; #import "sqlite"; #import "sqlite/orm";
Counter :: #type,distinct u64;
T :: struct { id: s64; @primary_key n: Counter; }
main :: () { db: Sqlite_Db; create_table(db, T); }
