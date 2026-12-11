// test: compile_fail("own_holes_mix_constant.jai:7:33: error[metaprogram-report]: sqlite/orm.query: holes and arguments after the SQL don't mix")
// With the ORM's own expansion of holes.
#import "Basic"; #import "sqlite"; #import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);
Row :: struct { email: string; }
SQL_TEXT :: "select email from users where age > %n";
main :: () {
    db: Sqlite_Db; n := 1; r := query(db, Row, SQL_TEXT, 99);
}
