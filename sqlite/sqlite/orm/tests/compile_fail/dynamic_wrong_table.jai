// test: compile_fail("dynamic_wrong_table.jai:4:55: error[call-no-operator]: no `operator &` for `Orm_Expr(User)` and `Orm_Expr(Post)`")
#load "../fail_support/models.jai";
main :: () {
    U: Orm_Columns(User); P: Orm_Columns(Post); q := (U.age > 3) & (P.id > 3);
}
