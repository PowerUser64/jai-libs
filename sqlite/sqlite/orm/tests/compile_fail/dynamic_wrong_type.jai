// test: compile_fail("dynamic_wrong_type.jai:4:28: error[call-no-operator]: no `operator >` for `Col(User, s64)` and `string`")
#load "../fail_support/models.jai";
main :: () {
    U: Columns(User); q := U.age > "thirty";
}
