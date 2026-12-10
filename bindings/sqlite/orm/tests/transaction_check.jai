// The compile-time check of a `for transaction` body. What it refuses is in compile_fail/tx_*; what's here has to compile,
// and to do what it says when it runs.

Tx_Row :: struct @table(tx_rows) { id: s64; @primary_key n: int; }

tx_db :: () -> Sqlite_Db {
    db := memory_db();
    create_table(db, Tx_Row);
    exec(db, "create unique index tx_one_n on tx_rows(n)");
    return db;
}

// Fails on a duplicate `n` and says nothing: what the check can't see.
tx_hiding_helper :: (db: Sqlite_Db, n: int) {
    insert_id(db, Tx_Row.{n = n});
}

checking_each_writer_compiles_and_commits :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        row, e1 := insert(db, Tx_Row.{n = 1});
        defer free_row(*row);
        if e1.kind { err = e1; break; }
        id, e2 := insert_id(db, Tx_Row.{n = 2});
        if e2.kind { err = e2; break; }
        up, e3 := upsert(db, Tx_Row.{n = 3}, #code it.n);
        defer free_row(*up);
        if e3.kind { err = e3; break; }
        added, e4 := insert_or_ignore(db, Tx_Row.[.{n = 4}]);
        if e4.kind { err = e4; break; }
        e5 := insert_many(db, Tx_Row.[.{n = 5}, .{n = 6}]);
        if e5.kind { err = e5; break; }
        e6 := update(db, Tx_Row.{id = id.value, n = 20});
        if e6.kind { err = e6; break; }
        changed, e7 := update_where(db, Tx_Row, #code it.n = 21, #code it.n == 20);
        if e7.kind { err = e7; break; }
        e8 := delete(db, Tx_Row.{id = id.value});
        if e8.kind { err = e8; break; }
        e9 := delete_by_id(db, Tx_Row, row.id);
        if e9.kind { err = e9; break; }
        gone, e10 := delete_where(db, Tx_Row, #code it.n == 3);
        if e10.kind { err = e10; break; }
        everyone, e11 := update_all(db, Tx_Row, #code it.n = it.n + 10);
        if e11.kind { err = e11; break; }
        expect_equal(added, 1);
        expect_equal(changed, 1);
        expect_equal(gone, 1);
        expect_equal(everyone, 3);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(n) from (select n from tx_rows order by n)"), "14,15,16");

    for transaction(db, *err) {
        emptied, e := delete_all(db, Tx_Row);
        if e.kind { err = e; break; }
        expect_equal(emptied, 3);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 0);
} @test

// Compiled for what it proves about the check, never run: these belong outside a transaction.
schema_writers_compile_when_checked :: (t: *Test) {
    never := false;
    if !never return;
    db: Sqlite_Db;
    plan: Schema_Plan;
    err: Sqlite_Error;
    for transaction(db, *err) {
        e1 := create_table(db, Tx_Row);
        if e1.kind break;
        e2 := create_tables(db, Type.[Tx_Row]);
        if e2.kind break;
        applied, e3 := migrate(db, Orm_Migration.[]);
        if e3.kind break;
        e4 := apply_plan(db, plan, .ADDITIVE);
        if e4.kind break;
    }
} @test

a_checked_failure_rolls_back_everything :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        _, e := insert_id(db, Tx_Row.{n = 1});
        if e.kind { err = e; break; }
        _, e2 := insert_id(db, Tx_Row.{n = 1});
        if e2.kind { err = e2; break; }
        expect(false, "a duplicate went in");
    }
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 0);
} @test

// Every shape here is correct, and refusing any of them is the bug this guards against.
the_ways_of_looking_at_an_error_all_compile :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    yes := true;
    no := false;

    Holder :: struct { error: Sqlite_Error; }
    holder: Holder;
    errors: [2] Sqlite_Error;
    take :: (e: Sqlite_Error) -> Sqlite_Error { return e; }

    for transaction(db, *err) {
        // In a condition, and passed on as an argument.
        if update(db, Tx_Row.{id = 99}).kind == .NONE { expect(yes); }
        expect_equal(take(update(db, Tx_Row.{id = 99})).kind, Sqlite_Error_Kind.NONE);

        // Into a member or an element, which the check takes as passing it on.
        _, holder.error = insert_id(db, Tx_Row.{n = 1});
        _, errors[1] = insert_id(db, Tx_Row.{n = 2});
        errors[0] = update(db, Tx_Row.{id = 99});

        // A name of `:` beside an assignment, as in orm_tracker.
        n:, err = update_where(db, Tx_Row, #code it.n = 3, #code it.n == 2);
        if err.kind break;
        expect_equal(n, 1);

        // Stored, then something else, then checked.
        _, stored := insert_id(db, Tx_Row.{n = 4});
        count_now := raw_int(db, "select count(*) from tx_rows");
        expect_equal(count_now, 3);
        if stored.kind { err = stored; break; }

        // Copied, and the copy is its business.
        _, original := insert_id(db, Tx_Row.{n = 5});
        copy := original;
        expect_equal(copy.kind, Sqlite_Error_Kind.NONE);

        // Through a pointer taken before the write.
        through: Sqlite_Error;
        pointer := *through;
        _, through = insert_id(db, Tx_Row.{n = 6});
        expect_equal(pointer.kind, Sqlite_Error_Kind.NONE);

        // Assigned in either arm of an `if`: one doesn't replace the other.
        either: Sqlite_Error;
        if yes { _, either = insert_id(db, Tx_Row.{n = 7}); } else { _, either = insert_id(db, Tx_Row.{n = 8}); }
        if either.kind { err = either; break; }

        // From an `ifx`.
        chosen := ifx no then update(db, Tx_Row.{id = 99}) else update(db, Tx_Row.{id = 98});
        if chosen.kind { err = chosen; break; }

        // Reused, with a look each time.
        again: Sqlite_Error;
        _, again = insert_id(db, Tx_Row.{n = 9});
        if again.kind { err = again; break; }
        _, again = insert_id(db, Tx_Row.{n = 10});
        if again.kind { err = again; break; }
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(holder.error.kind, Sqlite_Error_Kind.NONE);
    expect_equal(errors[1].kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 8);
} @test

blocks_loops_and_defers_compile_when_checked :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    yes := true;
    for transaction(db, *err) {
        // Nested blocks.
        if yes {
            if yes {
                _, e := insert_id(db, Tx_Row.{n = 1});
                if e.kind { err = e; break; }
            }
        }

        // A loop, with the check inside it, before or after the write.
        for 2..3 {
            _, e := insert_id(db, Tx_Row.{n = it});
            if e.kind { err = e; break; }
        }
        if err.kind break;
        looped: Sqlite_Error;
        for 4..5 {
            if looped.kind break;
            _, looped = insert_id(db, Tx_Row.{n = it});
        }
        if looped.kind { err = looped; break; }

        before: Sqlite_Error;
        for 12..13 {
            if before.kind { err = before; break; }
            _, before = insert_id(db, Tx_Row.{n = it});
        }
        if err.kind break;

        // A defer of something else, and a defer that does the looking.
        row, e := insert(db, Tx_Row.{n = 6});
        defer free_row(*row);
        if e.kind { err = e; break; }
        later: Sqlite_Error;
        defer if later.kind err = later;
        _, later = insert_id(db, Tx_Row.{n = 7});

        // A defer that clears a variable doesn't replace the error before the look at it: it runs afterwards.
        _, looked_at := insert_id(db, Tx_Row.{n = 10});
        defer looked_at = .{};
        if looked_at.kind { err = looked_at; break; }

        // A write inside a defer, checked there. It commits with the rest: the defer runs as the body ends.
        defer {
            _, e := insert_id(db, Tx_Row.{n = 8});
            if e.kind err = e;
        }

        // A write after a check of something else.
        if raw_int(db, "select count(*) from tx_rows") < 7 { err.kind = .ERROR; break; }
        _, e2 := insert_id(db, Tx_Row.{n = 9});
        if e2.kind { err = e2; break; }

        // Baking a write makes a procedure, and writes nothing yet.
        baked :: #bake_arguments insert_id(value = Tx_Row.{n = 11});
        _, e3 := baked(db);
        if e3.kind { err = e3; break; }

        // `return` hands its error on, in a procedure of its own.
        local :: (db: Sqlite_Db) -> Sqlite_Error { return update(db, Tx_Row.{id = 99}); }
        if local(db).kind break;
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 13);
} @test

an_inner_block_can_report_to_a_variable_outside_it :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err, inner_err, seen: Sqlite_Error;
    for transaction(db, *err) {
        for transaction(db, *inner_err) {
            _, seen = insert_id(db, Tx_Row.{n = 1});
        }
        if seen.kind || inner_err.kind { err = seen; break; }
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 1);
} @test

// The inner block's check leaves a variable from outside it to the outer one, which has to know `inner` is a database.
// Its refusing twin is compile_fail/tx_inner_iterator_error_never_read_outside.jai.
an_inner_iterator_can_report_to_a_variable_the_outer_block_reads :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err, inner_err: Sqlite_Error;
    for transaction(db, *err) {
        seen: Sqlite_Error;
        for inner: transaction(db, *inner_err) { _, seen = insert_id(inner, Tx_Row.{n = 1}); }
        if seen.kind || inner_err.kind { err = seen; break; }
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 1);
} @test

// Names with no declaration in the tree: a `using`'s, a local procedure's parameters, and `it_index`s. None is a database,
// so none of these calls is an ORM write.
names_the_tree_leaves_unresolved_are_worked_out :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    update :: (p: *int, by: int) { p.* += by; }
    delete :: (index: int, into: *int) { into.* += index; }
    Holder :: struct { hp: *int; }
    points, indexes := 0;
    holders: [2] Holder;
    for * holders it.hp = *points;
    items: [3] int;
    shards: [1] Sqlite_Db;
    shards[0] = db;
    for transaction(db, *err) {
        for holders { using it; update(hp, 1); }
        // Names a `using` can't list are unknown, so not taken for a database.
        for * holders { using it; update(hp, 1); }
        { h := holders[0]; using,only(hp) h; update(hp, 1); }
        // The innermost iterator is the one meant.
        for shards for items delete(it, *indexes);
        for items for shards { for holders { using it; update(hp, 1); } }
        { h: Holder = holders[0]; using h; update(hp, 10); }
        heal :: (using h: Holder) { update(hp, 100); }
        heal(holders[1]);
        bump :: (p: *int) { update(p, 1000); }
        bump(*points);
        delete(it_index, *indexes);
        for items delete(it_index, *indexes);
        for value, index: items delete(index, *indexes);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(points, 1121);
    expect_equal(indexes, 6);
} @test

names_from_using_an_enum_are_its_values :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    Kind :: enum { A; B; }
    last := Kind.B;
    delete :: (k: Kind, into: *Kind) { into.* = k; }
    for transaction(db, *err) {
        using Kind;
        delete(A, *last);
    }
    expect_equal(last, Kind.A);
} @test

// A `using` reaches only names after it in its own block, and an inner iterator hides it.
a_using_counts_only_where_it_reaches :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    delete :: (index: int, into: *int) { into.* += index; }
    Box :: struct { it: Sqlite_Db; it_index: Sqlite_Db; }
    items: [3] int;
    n := 0;
    for transaction(db, *err) {
        { box: Box; using box; }
        delete(it_index, *n);
        for items { delete(it, *n); later: Box; using later; }
        outer: Box;
        using outer;
        for items delete(it_index, *n);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 3);
} @test

// `unchecked_write` of an `ifx` excuses both arms. (Of two `insert`s it can't compile: `ifx` can't take two results.)
unchecked_write_of_an_ifx_excuses_both_arms :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1), (2)");
    err: Sqlite_Error;
    first := true;
    for transaction(db, *err) {
        unchecked_write(ifx first then update(db, Tx_Row.{id = 1, n = 10}) else update(db, Tx_Row.{id = 2, n = 20}));
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select sum(n) from tx_rows"), 12);
} @test

reads_need_no_check :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    err: Sqlite_Error;
    for transaction(db, *err) {
        n := count(db, Tx_Row);
        expect_equal(n, 1);
        count(db, Tx_Row);
        there := exists(db, Tx_Row, #code it.n == 1);
        expect(there);
        row := find(db, Tx_Row, 1);
        expect_equal(row.n, 1);
        rows := select(db, Tx_Row);
        defer free_rows(rows);
        expect_equal(rows.count, 1);
        one := find_where(db, Tx_Row, #code it.n == 1);
        expect_equal(one.n, 1);
        total := select_value(db, int, Tx_Row, #code it.n);
        expect_equal(total, 1);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
} @test

// Names are only the ORM's if the first argument is a database.
your_own_procedures_with_the_same_names_are_left_alone :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    total := 0;
    update :: (sum: *int, by: int) -> int { sum.* += by; return sum.*; }
    insert :: (sum: *int, by: int) -> int, bool { sum.* += by; return sum.*, true; }
    delete :: (sum: *int) { sum.* = 0; }
    players: [2] int;
    for transaction(db, *err) {
        // Variables of the body's own have no type in the tree, and an iterator no declaration.
        own := 0;
        update(*own, 1);
        copy := own;
        update(*copy, 1);
        pointer := *own;
        update(pointer, 1);
        for * players update(it, 1);
        for * one: players { insert(one, 1); delete(one); }
        expect_equal(own, 2);
        update(*total, 1);
        now := update(*total, 1);
        expect_equal(now, 2);
        insert(*total, 1);
        delete(*total);
        update(by = 5, sum = *total);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(total, 5);
} @test

unchecked_write_says_a_failure_is_fine_and_it_commits :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    err: Sqlite_Error;
    for transaction(db, *err) {
        unchecked_write(insert_id(db, Tx_Row.{n = 1}));    // A duplicate: fails, on purpose ignored.
        kept := unchecked_write(insert_id(db, Tx_Row.{n = 2}));
        expect(kept.value > 0);
        unchecked_write(update(db, Tx_Row.{id = kept.value, n = 3}));
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(n) from (select n from tx_rows order by n)"), "1,3");
} @test

unchecked_write_keeps_a_row_for_you_to_free :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        kept := unchecked_write(insert(db, Tx_Row.{n = 1}));
        defer free_row(*kept);
        expect_equal(kept.n, 1);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
} @test

// The limit the README states. If this ever stops committing, the README is wrong.
a_helper_called_from_the_body_can_still_hide_a_failure :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        tx_hiding_helper(db, 1);
        tx_hiding_helper(db, 1);    // Fails on the unique index, and nobody hears.
        tx_hiding_helper(db, 2);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(n) from (select n from tx_rows order by n)"), "1,2");
} @test

tx_hiding_macro :: (db: Sqlite_Db, n: int) #expand {
    insert_id(db, Tx_Row.{n = n});
}

// The README says a macro or a procedure pointer hides it too, and so does `#insert`.
macros_pointers_and_inserts_hide_a_failure_too :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    err: Sqlite_Error;
    pointer: (db: Sqlite_Db, n: int) = tx_hiding_helper;
    for transaction(db, *err) {
        tx_hiding_macro(db, 1);
        pointer(db, 1);
        #insert "insert_id(db, Tx_Row.{n = 1});";
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 1);
} @test

// A database whose type can't be worked out isn't taken for one, as the README says.
a_database_in_a_member_of_a_local_is_not_recognised :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    Holder :: struct { db: Sqlite_Db; }
    err: Sqlite_Error;
    for transaction(db, *err) {
        holder: Holder;
        holder.db = db;
        insert_id(holder.db, Tx_Row.{n = 1});
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 1);
} @test

// So is the raw `exec` of `sqlite`, which isn't an ORM call.
raw_exec_is_not_checked_either :: (t: *Test) {
    db := tx_db(); defer close(*db);
    err: Sqlite_Error;
    for transaction(db, *err) {
        exec(db, "insert into tx_rows(n) values (1)");
        exec(db, "insert into tx_rows(n) values (1)");
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 1);
} @test

// A variable that lives past the block can be looked at after it, which the check can't see. If nobody does, the failure
// is lost: this is the same limit, and the body still commits.
an_error_stored_outside_the_body_is_taken_as_passed_on :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    err, outside: Sqlite_Error;
    for transaction(db, *err) {
        _, outside = insert_id(db, Tx_Row.{n = 1});
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(outside.kind, Sqlite_Error_Kind.CONSTRAINT);
} @test

// Assigning the block's own error doesn't stop the commit: only `break` or `return` do.
setting_the_blocks_error_without_break_still_commits :: (t: *Test) {
    db := tx_db(); defer close(*db);
    exec(db, "insert into tx_rows(n) values (1)");
    err: Sqlite_Error;
    for transaction(db, *err) {
        _, e := insert_id(db, Tx_Row.{n = 2});
        if e.kind { err = e; break; }
        _, err = insert_id(db, Tx_Row.{n = 1});
    }
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from tx_rows"), 2);
} @test

// ---- Every public procedure taking a database has to be listed, so a new writer can't be forgotten ----

// Public procedures on a database that don't write through the ORM. A new one goes here if it only reads, or in
// `WRITE_CALLS` in orm/transaction_check.jai if it writes.
TX_NOT_WRITES :: string.[
    "check_schema", "clear_statement_cache", "close", "configure", "count", "count_dynamic", "count_statements",
    "each", "exists", "fetch", "fetch_checked", "fetch_one", "fetch_value", "fetch_values", "find", "find_where",
    "load_many", "load_one", "load_through", "migration_status", "nearest_models", "plan_schema", "query",
    "select", "select_dynamic", "select_value", "select_values", "transaction",
];

// One line per problem. Reads the module's source while compiling, so it needs nothing at run time.
tx_unlisted_procedures :: () -> string {
    Files :: #import "File_Utilities";
    F :: #import "File";
    S :: #import "String";
    folder := tprint("%..", #filepath);
    public: [..] string;
    for path: Files.file_list(folder) {
        if !S.ends_with(path, ".jai") continue;
        text := F.read_entire_file(path);
        exported := true;
        for line: S.split(text, "\n") {
            if S.begins_with(line, "#scope_") exported = S.begins_with(line, "#scope_export");
            if !exported continue;
            found, name, rest := S.split_from_left(line, " :: (");
            if !found || !name || name[0] == #char " " || name[0] == #char "/" continue;
            parameter := rest;
            comma := S.find_index_from_left(rest, #char ",");
            close_at := S.find_index_from_left(rest, #char ")");
            end := ifx comma >= 0 && comma < close_at then comma else close_at;
            if end < 0 continue;
            parameter.count = end;
            has_type, _, type := S.split_from_left(parameter, ": ");
            if !has_type continue;
            if type == "$D" || type == "Sqlite_Db" || type == "Orm_Database" || type == "*Orm_Database" array_add(*public, copy_string(name));
        }
    }
    listed: [..] string;
    table := F.read_entire_file(tprint("%../transaction_check.jai", #filepath));
    remaining := table;
    while true {
        found, _, after := S.split_from_left(remaining, ".{\"");
        if !found break;
        ok, name, rest := S.split_from_left(after, "\"");
        array_add(*listed, name);
        remaining = rest;
    }
    problems := "";
    has :: (names: [] string, name: string) -> bool { for names if it == name return true; return false; }
    for public if !has(listed, it) && !has(TX_NOT_WRITES, it) problems = tprint("%1%2 takes a database, and is in neither list\n", problems, it);
    for listed if !has(public, it) problems = tprint("%1%2 is listed as a write, and isn't a public procedure on a database\n", problems, it);
    for TX_NOT_WRITES if !has(public, it) problems = tprint("%1%2 is listed as not a write, and isn't a public procedure on a database\n", problems, it);
    return problems;
}

every_public_procedure_on_a_database_is_listed_as_writing_or_not :: (t: *Test) {
    PROBLEMS :: #run tx_unlisted_procedures();
    expect_equal(PROBLEMS, "");
} @test
