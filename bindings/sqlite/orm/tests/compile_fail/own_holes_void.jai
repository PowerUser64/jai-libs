// test: compile_fail("#assert failed: the hole `reset_temporary_storage()` in the query at own_holes_void.jai:7 has no value")
// With the ORM's own expansion of holes.
#import "Basic"; #import "sqlite"; #import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);
Row :: struct { email: string; }

main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, "select email from users where age > %(reset_temporary_storage())");
}
