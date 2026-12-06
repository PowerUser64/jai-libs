// test: compile_fail("delete_where_true.jai:4:54: error[metaprogram-report]: delete_where with `true` would touch every row. Say so with delete_all(db, User)")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; n := delete_where(db, User, #code true);
}
