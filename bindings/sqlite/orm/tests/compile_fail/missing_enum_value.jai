// test: compile_fail("missing_enum_value.jai:4:63: error[metaprogram-report]: Status has no value MISSING")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.state == .MISSING);
}
