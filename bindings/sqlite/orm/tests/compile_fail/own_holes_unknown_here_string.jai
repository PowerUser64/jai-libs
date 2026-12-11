// test: compile_fail("a hole of the query at own_holes_unknown_here_string.jai:7 */ nope")
// With the ORM's own expansion of holes.
#import "Basic"; #import "sqlite"; #import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);
Row :: struct { email: string; }

main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, #string END
select email from users
  where age > %nope
END);
}
