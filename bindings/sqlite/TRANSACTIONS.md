# Transactions in the ORM

For the rest of the ORM, see [ORM.md](ORM.md). The binding's own transactions are in [BINDING.md](BINDING.md).

## Transactions

```jai,ignore
err: Sqlite_Error;
for transaction(db, *err) {
    order, e := insert(db, Order.{total = 5});
    if e.kind { err = e; break; }       // `break` rolls back, keeping your reason in `err`.
    defer free_row(*order);
    _, e2 := insert_id(db, Line.{order = id_of(order)});
    if e2.kind { err = e2; break; }
    if nothing_to_do return;            // `return` rolls back too.
}                                       // The end commits. `continue` ends the body, so it commits too.
if err.kind print("not saved: %\n", err.message);
```

To leave it from a loop inside, give it a name: `for tx: transaction(db, *err)`, and `break tx;`.

A statement's failure doesn't end a transaction by itself: check each one and `break`, as above, or what came before it still commits.

So a body that drops the error of an ORM write doesn't compile:

```
main.jai:12:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error. If it fails,
the rest still commits. Check it: `value, e := insert_id(...); if e.kind { err = e; break; }`. If a failure here really
doesn't matter, say so: `unchecked_write(insert_id(...))`.
```

**The check is a help, not a promise.** It follows names through the text of the body, so it can miss a write: [what it can't see](#what-the-check-cant-see) lists what's known. With the official compiler it doesn't run at all.

The writes are `insert`, `insert_id`, `upsert`, `insert_many`, `insert_or_ignore`, `update`, `update_where`, `update_all`, `delete`, `delete_by_id`, `delete_where`, `delete_all`, `create_table`, `create_tables`, `migrate` and `apply_plan`, anywhere in the body, including nested blocks, loops and `defer`.

| In a body | |
|---|---|
| `insert_id(db, x);` | Refused |
| `id := insert_id(db, x);`, `insert_id(db, x).value` | Refused: the value is taken and the error dropped |
| `ifx c then update(db, x) else update(db, y);`, `_ = update(db, x).kind;`, `_ = (ifx c then update(db, x) else update(db, y)).kind;` | Refused |
| `id, _ := insert_id(db, x);`, `_ = update(db, x);` | Refused |
| `_, e := insert_id(db, x);` and `e` never mentioned again, or only as `_ = e;`, `_ := e;` or `_ = e.kind;` | Refused |
| `_, e = insert_id(db, x); _, e = insert_id(db, y);` with no look between | Refused |
| `for rows { _, e = insert_id(db, it); }` with `e` declared outside and no look inside the loop | Refused |
| `_, e := insert_id(db, x); if e.kind { err = e; break; }`, at any depth | Fine |
| `e := update(db, x);` and any later mention of `e`, `if update(db, x).kind break;`, `report(update(db, x));`, `return update(db, x);` | Fine |
| `_, err = insert_id(db, x);`, or into a member or an element | Fine: passed on |
| Reads: `select`, `find`, `count` and the rest | Fine: a failed read writes nothing |
| `unchecked_write(insert_id(db, x));` | Fine: you said so |

`unchecked_write` is the one way to say a failure really doesn't matter, and it's easy to search for. It hands back the call's first result, which stays yours: a row from `insert` or `upsert` has to be kept and freed, `kept := unchecked_write(insert(db, x)); defer free_row(*kept);`, so that call alone doesn't compile, and nor does `_ = unchecked_write(insert(db, x));` or an `ifx` that drops one. It takes a call with a result, as every ORM write has, and doesn't compile on a procedure returning nothing. `, _` isn't a way to say it, as it's what people type to quiet a compiler. Without `unchecked_write`, the only way to mean it would be an empty `if e.kind {}`, which says it less clearly.

Your own procedures are left alone, even with the same names: `update(*state, dt)` is fine, since the check also looks for a database as the first argument. A procedure of yours named like an ORM write and taking a `Sqlite_Db` first is treated as one. A test fails if a public procedure taking a database is in neither the list of writes nor the list of those that don't write, so a new one can't be forgotten.

## What the check can't see

**With the official compiler, nothing is checked:** its syntax tree doesn't say what a name in the body was declared as. A warning says so when you build. Look at the error of every write yourself.

It reads the body as written. It's a check for a common mistake, and doesn't prove a transaction is right.

- **A procedure called from the body can still hide a failure.** If `add_tag(db, x)` calls `insert_id` and ignores the error, the body compiles, and the rest commits. The same goes for code from `#insert` or a macro, a procedure pointer, and a `#bake_arguments` that fixes the database. If a helper can fail, have it return the error, and check that.
- **A database whose type can't be worked out isn't recognised, so a write on it isn't refused.** The check prefers that to refusing code that has nothing to do with it. It can tell the block's own iterator; a variable declared in the body with a type or from a plain value, as in `local := db`, `p := *db;` then `p.*`, or `ifx c then a else b`; an item of an array in a loop, and its `it_index`; a local procedure's parameter; and a name a `using` brings in from a variable holding a struct, or a pointer to one. It can't tell a member or element of one, as in `holder.db` with `holder` declared in the body, or the first name of `local, e := open_database(...)`.
- **A `using` whose names it can't list makes them all unknown.** That's a `using` with `only`, `except` or `map`, a `using` of a type, as in `using Kind;` for an enum's values, or of something whose type it can't work out, such as the item of a loop over something other than an array. In its scope, any name it could bring in is taken for unknown, even the block's own `it`: `using thing; insert_id(it, x);` compiles. A `using` it can list, such as `using holder;` with `holder: Holder` holding `db: Sqlite_Db`, is followed, so `insert_id(db, x);` after it is refused.
- **Raw SQL isn't covered, including the ORM's own.** `exec` and `query_*` belong to `sqlite`, and the ORM's `fetch`, `fetch_value` and `query` take SQL that can write just as well, as in `insert ... returning id`. None of them is taken for a write, so an unchecked `exec(db, "insert ...")` or `fetch_value(db, int, "insert ... returning id")` in a body compiles, and if it fails, the rest still commits.
- **Any mention of the variable counts as looking.** `if e.kind {}` passes, and so does a look in only one arm of an `if`. It doesn't follow every path. So do `e.kind = .NONE;`, which wipes the error, `_ = e.kind == .NONE;`, and copying it, `e2 := e;`, with the copy never looked at. Taking its address, `p := *e;`, counts as passing it on.
- **An error stored outside the body counts as passed on,** in a variable declared outside the block, a member or an element, as what happens after the block can't be seen. Only `break` and `return` stop the commit, so setting `err` without a `break` still commits what the body did.
- A write followed at once by `break` is refused like any other, although the rollback makes the failure harmless. Check it anyway, or use `unchecked_write`.

## The write lock

`transaction` takes the write lock at the start, waiting up to the busy timeout. Inside another transaction it becomes a savepoint, so an inner `break` undoes only the inner body. A failed commit lands in `err`, and is rolled back.

That's why it isn't SQLite's default. A deferred transaction that reads and then writes can't wait for the lock it needs: SQLite fails it at once with `.BUSY`, whatever the timeout, as its snapshot may be stale. With four threads doing that on one WAL file and a 5-second timeout, about 250 to 350 of 400 transactions failed from one run to the next, and none with the lock taken first. So for a transaction that only reads, and shouldn't hold up writers, say `mode = .DEFERRED`. On a connection under `PRAGMA query_only`, you must: the default gives `.READONLY`, as taking the write lock is what that pragma refuses.
