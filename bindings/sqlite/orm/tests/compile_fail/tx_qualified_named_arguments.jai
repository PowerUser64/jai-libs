// test: compile_fail("tx_qualified_named_arguments.jai:7:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error.")
#load "../fail_support/models.jai";
Orm :: #import "sqlite/orm";
main :: () {
    db: Sqlite_Db; err: Sqlite_Error;
    for transaction(db, *err) {
        Orm.insert_id(value = User.{}, db = db);
    }
}
