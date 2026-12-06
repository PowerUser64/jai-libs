// test: compile_fail("dynamic_wrong_type.jai:4:32: error[call-no-operator]: no `operator >` for `Orm_Col(User, s64)` and `string`")
#load "../fail_support/models.jai";
main :: () {
    U: Orm_Columns(User); q := U.age > "thirty";
}
