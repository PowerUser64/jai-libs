// test: compile_fail("T.cents: @default takes the initializer, and what a codec makes of it can't be worked out here")
#import "Basic"; #import "sqlite"; #import "sqlite/orm";
T :: struct { id: s64; @primary_key cents: Cents; @default
}
Cents :: struct { value: s64; SQL_TYPE :: "INTEGER"; sql_encode :: (c: Cents) -> s64 { return c.value; } sql_decode :: (raw: s64) -> Cents { return .{raw}; } }
main :: () { db: Sqlite_Db; create_table(db, T); }
