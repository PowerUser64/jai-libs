// test: compile_fail("dynamic_wrong_table.jai:4:47: error[call-no-operator]: no `operator &` for `Expr(User)` and `Expr(Post)`")
#load "../fail_support/models.jai";
main :: () {
    U: Columns(User); P: Columns(Post); q := (U.age > 3) & (P.id > 3);
}
