// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("own_holes_checked_bad_column.jai:7:33: error[metaprogram-report]: no such column: emial")
// With the ORM's own expansion of holes.
#import "Basic"; #import "sqlite"; #import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);
Row :: struct { email: string; }
User :: struct @table(users) { id: s64; @primary_key email: string; age: int; }
main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, "select emial from users where age > %n", schema = Type.[User]);
}
