// test: compile_fail("bad_fk_action.jai:5:13: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.o: @on_delete(explode): the choices are")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key o: Id(Org); @on_delete(explode) }
main :: () {
    db: Db; create_table(db, Bad);
}
