// An ORM layer over the sqlite binding: a struct is the schema, filters are checked Jai expressions, and nothing runs
// SQL except a call you can see.
//
//     #import "Basic";
//     #import "sqlite";
//     #import "sqlite/orm";     // Plain import: `for` over results needs it.
//
//     User :: struct @table(users) {
//         id:    s64;    @primary_key
//         email: string; @unique
//         age:   int = 18;
//     }
//
//     main :: () {
//         db := open_database(":memory:");
//         defer close(*db);
//         create_table(db, User);
//         insert_id(db, User.{email = "ada@example.com", age = 36});
//
//         min := 30;
//         adults, err := select(db, User, #code it.age > min, order_by = #code it.email);
//         defer free_rows(adults);
//         for adults print("% is %\n", it.email, it.age);
//     }
//
// Ownership: [select], [find], [insert], [fetch] and the loaders allocate in `context.allocator`, so the caller frees
// with [free_rows] or [free_row], or passes `,, temp`. [each] borrows from SQLite until the next iteration. Messages in
// a Sqlite_Error are in temporary storage. SQLite keeps its own memory, which `context.allocator` does not touch.
//
// Importing this module costs a program nothing unless it imports it: `sqlite` does not depend on it.

#module_parameters(
    BUILD_CHECK_LIBRARY := true,   // Whether `fetch_checked` and friends may build their compile-time SQLite with `cc`.
    CHECK_LIBRARY := ""            // A SQLite shared library to use for them instead. It is never linked into your program.
);

#load "model.jai";
#load "values.jai";
#load "connection.jai";
#load "filter.jai";
#load "crud.jai";
#load "transaction.jai";
#load "fetch.jai";
#load "migrate.jai";
#load "plan.jai";
#load "compile_check.jai";
#load "relations.jai";
#load "dynamic.jai";
#load "extras.jai";

#scope_module

#import "Basic";
#import "String";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "sqlite";
Print :: #import "Program_Print";
