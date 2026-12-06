// test: compile_fail("enum_parameter_wrong_type.jai:5:82: error[metaprogram-report]: `v` is a Other, which cannot be compared with `state` (Status)")
#load "../fail_support/models.jai";
Other :: enum u8 { ACTIVE; }
main :: () {
    db: Sqlite_Db; v := Other.ACTIVE; rows := select(db, User, #code it.state == v);
}
