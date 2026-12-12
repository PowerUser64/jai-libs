// A model becomes SQL while compiling: notes, type info, `#run`.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) {
    id:    s64;    @primary_key
    email: string; @unique
    age:   int = 18;
    nick:  Orm_Nullable(string);
}
SQL :: #run create_table_sql(User);
WANTED :: "CREATE TABLE IF NOT EXISTS \"users\" (\"id\" INTEGER PRIMARY KEY, \"email\" TEXT NOT NULL UNIQUE, \"age\" INTEGER NOT NULL, \"nick\" TEXT) STRICT";

main :: () {
    if SQL == WANTED print("PASS 02_model_sql\n"); else print("FAIL %\n", SQL);
}
