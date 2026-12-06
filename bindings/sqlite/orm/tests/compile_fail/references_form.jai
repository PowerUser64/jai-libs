// test: compile_fail("references_form.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.o: @references(orgs) should be @references(table.column)")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key o: int; @references(orgs) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
