// test: compile_fail("so they cannot be compared")
#import "Basic"; #import "sqlite"; #import "sqlite/orm";
T :: struct { id: s64; @primary_key at: Apollo_Time; cents: Cents; }
Cents :: struct { value: s64; SQL_TYPE :: "INTEGER"; sql_encode :: (c: Cents) -> s64 { return c.value; } sql_decode :: (raw: s64) -> Cents { return .{raw}; } }
main :: () { db: Sqlite_Db; n, err := count(db, T, #code it.at == it.cents); }
