// An ORM layer over the sqlite binding: a struct is the schema, filters are checked Jai expressions, and nothing runs
// SQL except a call you can see.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, User);
//     insert_id(db, User.{email = "ada@example.com", age = 36});
//
//     min := 30;
//     adults, err := select(db, User, #code it.age > min, order_by = #code it.email);
//     defer free_rows(adults);
//     assert(err.kind == .NONE && adults[0].email == "ada@example.com");
// }
// ```
//
// A plain `#import "sqlite/orm";` is needed for `for` over [each] and [transaction], or a local `using`. `Orm_Nullable` and
// `Orm_Id` are the member types a model adds to what `sqlite` reads.
//
// Memory, the same rule as `sqlite`: SQLite allocates its own connections and statements with `malloc`, not
// `context.allocator`. Of what this module hands you:
//   - Data you asked for ([insert], [find], [select], [select_value], [select_values], [fetch], [fetch_values], [query],
//     the `load_*` procedures, [nearest_models], [migration_status], [plan_schema], and `sqlite`'s `query_*` and
//     `copy_row`) comes from `context.allocator`. Free it with `free_row`, `free_rows`, [free_values], [free_loaded] or
//     [free_plan], or pass `,, temp` or a pool at the call.
//   - Data read in place ([each], [read_model], [read_value]) is borrowed from SQLite until the next iteration.
//   - Text for display ([to_sql], [filter_sql], [plan_as_sql], the `message` in a `Sqlite_Error`) is in temporary storage.
//
// `free_row` and `free_rows` belong to `sqlite`, and work on anything from either module. Members marked `@ignore` are
// neither copied nor freed. Call them under the allocator the row was made with. [free_loaded] and [free_plan] remember
// theirs.
//
// To reach the raw C API alongside this, write `C :: #import "sqlite/c";`, which is the module this one uses.
//
// A `[N] float32` member with `@vector(N,cos)` or `@vector(N,l2)` is stored in a vec1 table of its own and searched with
// [nearest_models]; that needs `enable_sqlite_vectors()` from `sqlite/vector` before opening the connection. A column
// noted `@vector_filter` is copied into the vector tables, so that the search can filter on it as it goes.
//
// Importing this module costs a program nothing unless it imports it: `sqlite` does not depend on it.

#module_parameters(
    BUILD_CHECK_LIBRARY := true,   // Whether `fetch_checked` and friends may build their compile-time SQLite with `cc`.
    CHECK_LIBRARY := ""            // A SQLite shared library to use for them instead. It is never linked into your program.
)(
    ORM_TEST_OWN_HOLES := false    // For this module's tests: expand `query`'s holes as without Jacket. Leave it off.
);

#load "model.jai";
#load "values.jai";
#load "connection.jai";
#load "filter.jai";
#load "crud.jai";
#load "transaction.jai";
#load "transaction_check.jai";
#load "fetch.jai";
#load "migrate.jai";
#load "plan.jai";
#load "compile_check.jai";
#load "relations.jai";
#load "dynamic.jai";
#load "extras.jai";
#load "vectors.jai";

#scope_module

#import "Basic";
#import "String";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "sqlite";
C :: #import "sqlite/c";
Json :: #import,dir "json";
Print :: #import "Program_Print";
