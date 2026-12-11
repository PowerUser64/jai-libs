// test: compile_fail("a hole of the query at own_holes_unknown_in_parens.jai:7 */ nope + 1")
// With the ORM's own expansion of holes.
#import "Basic"; #import "sqlite"; #import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);
Row :: struct { email: string; }

main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, "select email from users where age > %(nope + 1)");
}
