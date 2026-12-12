// test: compile_fail("`y` is a s64, which cannot be compared with `cents` (Cents)")
#import "Basic"; #import "sqlite"; #import "sqlite/orm";
T :: struct { id: s64; @primary_key cents: Cents; }
Cents :: struct { value: s64; SQL_TYPE :: "INTEGER"; sql_encode :: (c: Cents) -> s64 { return c.value; } sql_decode :: (raw: s64) -> Cents { return .{raw}; } }
main :: () { db: Sqlite_Db; x: Cents; y := 20; n, err := count(db, T, #code coalesce(it.cents, x) == y); }
