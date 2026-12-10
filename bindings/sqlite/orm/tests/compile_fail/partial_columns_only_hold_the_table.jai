// test: compile_fail("partial_columns_only_hold_the_table.jai:4:55: error[no-member]: type `Orm_Columns(Orm_Partial(User, "id, email"))` has no member `nothing`")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () { db: Sqlite_Db; C: Orm_Columns(A); q := C.nothing > 1; }
