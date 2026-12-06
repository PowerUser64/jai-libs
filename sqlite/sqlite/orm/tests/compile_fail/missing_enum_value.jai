// test: compile_fail("missing_enum_value.jai:4:56: error[metaprogram-report]: Status has no value MISSING")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.state == .MISSING);
}
