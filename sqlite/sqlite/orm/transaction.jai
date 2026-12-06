// Transactions as a block.

#scope_export

// Runs the body of a `for` in a transaction: it commits when the body ends or `continue`s, and rolls back on `break`
// and on `return`. `error` is required, and is OK or the failure afterwards. To abandon with a reason, set it and break.
// Inside another transaction it becomes a savepoint, so an inner `break` undoes only the inner body.
//
//     err: Sqlite_Error;
//     for transaction(db, *err) {
//         order, e := insert(db, Order.{total = 5});
//         if e.code { err = e; break; }
//         insert_id(db, Line.{order = id_of(order)});
//     }
//     if err.code print("not saved: %\n", err.message);
transaction :: (db: $D, error: *Sqlite_Error, mode := Transaction_Mode.DEFERRED) -> Transaction_Block
#modify { return orm_db_modify(D); } {
    return .{orm_db(db), error, mode};
}

Transaction_Block :: struct {
    db: Db;
    error: *Sqlite_Error;
    mode: Transaction_Mode;
}

for_expansion :: (block: Transaction_Block, body: Code, flags: For_Flags) #expand {
    #assert(flags == 0, "sqlite/orm: transaction() is not a loop you can reverse or take by pointer");
    db := block.db;
    block.error.* = .{};
    nested := in_transaction(db);
    opened := ifx nested then savepoint(db, "orm_transaction") else begin_only(db, block.mode);
    if opened.code {
        block.error.* = opened;
    } else {
        `it := db;
        `it_index := 0;
        done := false;
        // The body sits in the first pass of a loop: reaching the second means it ended or used `continue`. A `break` or
        // `return` never gets there.
        defer if !done {
            failure := undo_transaction(db, nested);
            if failure.code && !block.error.code block.error.* = failure;
        }
        for pass: 0..1 {
            if pass == 1 {
                failure := finish_transaction(db, nested);
                if failure.code {
                    block.error.* = failure;
                } else {
                    done = true;
                }
                break;
            }
            #insert body;
        }
    }
}

#scope_module

begin_only :: (db: Db, mode: Transaction_Mode) -> Sqlite_Error {
    tx, err := begin(db, mode);
    return err;
}

finish_transaction :: (db: Db, nested: bool) -> Sqlite_Error {
    if nested return release_savepoint(db, "orm_transaction");
    return exec(db, "COMMIT");
}

undo_transaction :: (db: Db, nested: bool) -> Sqlite_Error {
    if nested {
        err := rollback_to_savepoint(db, "orm_transaction");
        if err.code return err;
        return release_savepoint(db, "orm_transaction");
    }
    // SQLite itself rolls back after some failures, such as a full disk.
    if !in_transaction(db) return .{};
    return exec(db, "ROLLBACK");
}
