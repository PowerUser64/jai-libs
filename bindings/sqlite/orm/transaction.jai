// Transactions as a block.

#scope_export

// Runs the body of a `for` in a transaction: it commits when the body ends or `continue`s, and rolls back on `break`
// and on `return`. `error` is required, and is OK or the failure afterwards. To abandon with a reason, set it and break.
// Inside another transaction it becomes a savepoint, so an inner `break` undoes only the inner body.
//
// It takes the write lock at the start, waiting up to the busy timeout. A transaction that starts by reading and then
// writes can't wait for a lock it needs later: SQLite fails it at once with `.BUSY`, whatever the timeout. For a
// transaction that only reads, and so shouldn't hold up writers, say `mode = .DEFERRED`. Under `PRAGMA query_only` you must:
// the write lock is what it refuses, so the default gives `.READONLY`.
//
// A failed statement doesn't end the transaction, so what came before it would still commit. So this refuses to compile a
// body with an ORM write whose error is dropped, overwritten or never looked at. [unchecked_write] says you mean it. The
// check reads only the body as written: a procedure called from it can still hide a failure.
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
// SCHEMA :: Type.[User];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     err: Sqlite_Error;
//     for transaction(db, *err) {
//         user, e := insert(db, User.{email = "a@x"});
//         defer free_row(*user);
//         if e.kind { err = e; break; }
//         _, e2 := insert_id(db, User.{email = "b@x", age = user.age + 1});
//         if e2.kind { err = e2; break; }
//     }
//     assert(err.kind == .NONE);
//     assert(query_value(db, int, "select count(*) from users") == 2);
//
//     for transaction(db, *err) {
//         _, e := insert_id(db, User.{email = "c@x"});
//         assert(e.kind == .NONE);
//         break;
//     }
//     assert(query_value(db, int, "select count(*) from users") == 2);
// }
// ```
transaction :: (db: $D, error: *Sqlite_Error, mode := Sqlite_Transaction_Mode.IMMEDIATE) -> Transaction_Block
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    return .{orm_db(db), error, mode};
}

// What [transaction] returns, for `for` to go over.
Transaction_Block :: struct {
    db: Sqlite_Db;
    error: *Sqlite_Error;
    mode: Sqlite_Transaction_Mode;
}

// See [transaction].
for_expansion :: (block: Transaction_Block, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "sqlite/orm: transaction() is not a loop you can reverse or take by pointer";
    #if #exists(BUILD_OS) #run check_transaction_body(body);
    else                  #run say_transactions_are_unchecked();    // That compiler doesn't say what the names in the body are.
    db := block.db;
    block.error.* = .{};
    nested := in_transaction(db);
    opened := ifx nested then savepoint(db, "orm_transaction") else begin_only(db, block.mode);
    if opened.kind {
        block.error.* = opened;
    } else {
        it := db;
        it_index := 0;
        done := false;
        // The body sits in the first pass of a loop: reaching the second means it ended or used `continue`. A `break` or
        // `return` never gets there.
        defer if !done {
            failure := undo_transaction(db, nested);
            if failure.kind && !block.error.kind block.error.* = failure;
        }
        for pass: 0..1 {
            if pass == 1 {
                failure := finish_transaction(db, nested);
                if failure.kind {
                    block.error.* = failure;
                } else {
                    done = true;
                }
                break;
            }
            #scope_bind(iterators)(it, it_index);
            #insert,scope(body_scope) body;
        }
    }
}

#scope_module

begin_only :: (db: Sqlite_Db, mode: Sqlite_Transaction_Mode) -> Sqlite_Error {
    _, err := begin(db, mode);
    return err;
}

finish_transaction :: (db: Sqlite_Db, nested: bool) -> Sqlite_Error {
    if nested return release_savepoint(db, "orm_transaction");
    return exec(db, "COMMIT");
}

undo_transaction :: (db: Sqlite_Db, nested: bool) -> Sqlite_Error {
    if nested {
        err := rollback_to_savepoint(db, "orm_transaction");
        if err.kind return err;
        return release_savepoint(db, "orm_transaction");
    }
    // SQLite itself rolls back after some failures, such as a full disk.
    if !in_transaction(db) return .{};
    return exec(db, "ROLLBACK");
}
