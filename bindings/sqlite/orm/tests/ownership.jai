// Stage 2: who owns what. The test runner's tracking allocator fails any of these on a leak, so a passing test also
// proves `free_rows` and `free_row` release everything.
#import "Flat_Pool";

Counting :: struct { allocations: int; inner: Allocator; }

counting_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    state := cast(*Counting) data;
    if mode == .ALLOCATE || mode == .RESIZE state.allocations += 1;
    return state.inner.proc(mode, size, old_size, old_memory, state.inner.data);
}

results_survive_a_temporary_storage_reset :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := select(db, Person, order_by = #code it.id);
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    row, found := find(db, Person, 2);
    defer free_row(*row);
    reset_temporary_storage();
    for 1..64 talloc(4096);    // Overwrite what temporary storage held.
    expect_equal(rows[0].email, "ada@x");
    expect_equal(rows[0].nick.value, "A");
    expect_equal(row.email, "bob@y");
} @test

comma_comma_temp_allocates_only_in_temp :: (t: *Test) {
    db := people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    wrapped := Allocator.{counting_proc, *counter};
    {
        push_allocator(wrapped);
        rows, err := select(db, Person, (#code it.age > 0),, temp);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE);
        expect_equal(rows.count, 4);
        expect_equal(rows[0].email.count > 0, true);
        row := find(db, Person, 1,, temp);
        expect_equal(row.nick.value, "A");
    }
    expect_equal(counter.allocations, 0);
} @test

default_allocator_is_the_context_allocator :: (t: *Test) {
    db := people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    wrapped := Allocator.{counting_proc, *counter};
    rows: [] Person;
    {
        push_allocator(wrapped);
        rows = select(db, Person, #code it.age > 0);
    }
    expect(counter.allocations > 4);    // The array and the strings.
    {
        push_allocator(wrapped);
        free_rows(rows);
    }
} @test

pool_results_read_after_temp_reset_and_reset_cleanly :: (t: *Test) {
    db := people_db(); defer close(*db);
    pool: Flat_Pool;
    defer fini(*pool);
    page := Allocator.{flat_pool_allocator_proc, *pool};
    rows, err := select(db, Person, #code it.age > 0, order_by = (#code it.id),, allocator = page);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(pool.current_point != pool.memory_base);
    reset_temporary_storage();
    expect_equal(rows[3].email, "o'neil");
    reset(*pool);
    expect_equal(pool.current_point, pool.memory_base);
} @test

each_allocates_nothing_and_strings_are_borrowed :: (t: *Test) {
    db := people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    wrapped := Allocator.{counting_proc, *counter};
    err: Sqlite_Error;
    total := 0;
    {
        push_allocator(wrapped);
        for each(db, Person, error = *err) total += it.email.count;
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(total, 5 + 5 + 6 + 6);
    expect_equal(counter.allocations, 0);
} @test

copy_row_keeps_a_row_past_the_loop :: (t: *Test) {
    db := people_db(); defer close(*db);
    err: Sqlite_Error;
    kept: Person;
    for each(db, Person, #code it.id == 1, error = *err) kept = copy_row(it);
    defer free_row(*kept);
    // More steps on the same connection overwrite SQLite's own buffers.
    other := raw_text(db, "select group_concat(email_address) from people");
    expect_equal(kept.email, "ada@x");
    expect_equal(kept.nick.value, "A");
} @test

free_row_is_safe_twice_and_on_empty :: (t: *Test) {
    db := people_db(); defer close(*db);
    row := find(db, Person, 1);
    free_row(*row);
    free_row(*row);
    expect_equal(row.email, "");
    empty: Person;
    free_row(*empty);
    none: [] Person;
    free_rows(none);
} @test

empty_strings_allocate_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Org);
    exec(db, "insert into orgs(id, name) values (1, '')");
    counter: Counting;
    counter.inner = context.allocator;
    wrapped := Allocator.{counting_proc, *counter};
    {
        push_allocator(wrapped);
        org, found := find(db, Org, 1);
        expect(found);
        expect_equal(org.name, "");
    }
    expect_equal(counter.allocations, 0);
} @test

a_failed_select_frees_what_it_read_and_returns_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table Loose4(id integer primary key, name text); insert into Loose4 values (1, 'a'), (2, 'b'), (3, null)");
    Loose4 :: struct { id: s64; @primary_key name: string; }
    rows, err := select(db, Loose4, order_by = #code it.id);
    expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(rows.count, 0);    // And the tracking allocator finds no leak of the first two.
} @test

error_messages_are_temporary :: (t: *Test) {
    db := memory_db(); defer close(*db);
    _, err := select(db, Person);
    expect(contains(err.message, "no such table"));
    // Nothing to free: a leak here would fail the test.
} @test

// ---- The one rule, and the places that didn't follow it -----------------------------------------------------------------

query_and_orm_results_follow_one_rule :: (t: *Test) {
    db := people_db(); defer close(*db);
    Email :: struct { email_address: string; }
    from_query, err := query_all(db, Email, "select email_address from people order by id");
    defer free_rows(from_query);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    from_fetch, err2 := fetch(db, Email, "select email_address from people order by id");
    defer free_rows(from_fetch);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    one := query_row(db, Email, "select email_address from people order by id");
    defer free_row(*one);
    text := query_value(db, string, "select email_address from people order by id");
    defer free(text);
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(from_query[0].email_address, from_fetch[0].email_address);
    expect_equal(one.email_address, "ada@x");
    expect_equal(text, "ada@x");
} @test

select_value_keeps_its_string_past_the_statement :: (t: *Test) {
    db := people_db(); defer close(*db);
    long_address := "someone.with.a.long.address.that.does.not.fit.in.a.small.buffer@example.com";
    exec(db, "update people set email_address = ? where id = 1", long_address);
    text, err := select_value(db, string, Person, #code it.email, #code it.id == 1);
    defer free(text);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    maybe, err2 := select_value(db, Orm_Nullable(string), Person, #code it.nick, #code it.id == 1);
    defer free(maybe.value);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    // Other work on the statement and the connection reuses the memory a borrowed string pointed at.
    exec(db, "update people set email_address = 'x', nick = 'y' where id = 1");
    select_value(db, int, Person, #code it.age, #code it.id == 1);
    raw_int(db, "select count(*) from people");
    expect_equal(text, long_address);
    expect_equal(maybe.value, "A");
} @test

Defaulted :: struct @table(defaulted) {
    id:   s64;    @primary_key
    name: string = "a_default"; @default('a_default')
}

a_row_not_found_is_safe_to_free :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Defaulted);
    // A literal default in any of these would crash the free.
    row, found := find(db, Defaulted, 99);
    defer free_row(*row);
    expect(!found);
    expect_equal(row.name, "");

    other, found2 := find_where(db, Defaulted, #code it.id == 99);
    defer free_row(*other);
    expect(!found2);

    raw, found3 := fetch_one(db, Defaulted, "select id, name from defaulted");
    defer free_row(*raw);
    expect(!found3);

    closed := memory_db();
    close(*closed);
    bad, err := insert(closed, Defaulted.{id = 1});
    defer free_row(*bad);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(bad.name, "");
} @test

migration_status_owns_its_names :: (t: *Test) {
    db := memory_db(); defer close(*db);
    first := Orm_Migration.[.{1, "0001_a.sql", "create table a(x);"}, .{2, "0002_b.sql", "create table b(x);"}];
    migrate(db, first);
    only_second := Orm_Migration.[first[1]];
    states, err := migration_status(db, only_second);
    defer free_rows(states);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(states.count, 2);
    expect_equal(states[0].name, "0002_b.sql");
    expect_equal(states[1].name, "0001_a.sql");    // From the ledger, which used to be temporary.
    expect_equal(states[1].status, Orm_Migration_Status.MISSING);
} @test

free_plan_uses_the_allocator_that_made_it :: (t: *Test) {
    db := memory_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    plan: Schema_Plan;
    err: Sqlite_Error;
    {
        push_allocator(Allocator.{counting_proc, *counter});
        plan, err = plan_schema(db, Type.[Org]);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(plan.steps.count > 0);
    pool: Flat_Pool;
    defer fini(*pool);
    {
        // Freed in a different context, where a bare `free` would go to the wrong allocator.
        push_allocator(Allocator.{flat_pool_allocator_proc, *pool});
        free_plan(*plan);
        free_plan(*plan);
    }
    expect_equal(plan.steps.count, 0);
    empty: Schema_Plan;
    free_plan(*empty);
} @test

free_loaded_uses_the_allocator_that_made_it :: (t: *Test) {
    db := people_db(); defer close(*db);
    orgs := select(db, Org, order_by = (#code it.id),, temp);
    loaded, err := load_many(db, orgs, Person);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(loaded.rows.count > 0);
    pool: Flat_Pool;
    defer fini(*pool);
    {
        push_allocator(Allocator.{flat_pool_allocator_proc, *pool});
        free_loaded(*loaded);
        free_loaded(*loaded);
    }
    expect_equal(loaded.rows.count, 0);
    none: Loaded_Many(Person);
    free_loaded(*none);

    people := select(db, Person, order_by = (#code it.id),, temp);
    parents, err2 := load_one(db, people, Org);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    {
        push_allocator(Allocator.{flat_pool_allocator_proc, *pool});
        free_loaded(*parents);
    }
    expect_equal(parents.rows.count, 0);
} @test

close_zeroes_a_database :: (t: *Test) {
    d, err := open_database(":memory:");
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    create_table(d, Org);
    close(*d);
    expect(d.handle == null);
    expect(d.cache == null);
    close(*d);
    zero: Orm_Database;
    close(*zero);
    _, closed := select(zero, Org);
    expect_equal(closed.kind, Sqlite_Error_Kind.MISUSE);
    n, closed2 := count(zero, Org);
    expect_equal(n, 0);
    expect_equal(closed2.kind, Sqlite_Error_Kind.MISUSE);
    tx_err: Sqlite_Error;
    for transaction(zero, *tx_err) expect(false, "the body of a transaction on a zero connection ran");
    expect_equal(tx_err.kind, Sqlite_Error_Kind.MISUSE);
} @test

Json_Note :: struct { title: string; tags: [] string; }
Noted :: struct @table(noted) {
    id:   s64;       @primary_key
    note: Json_Note; @json
    cache: string;   @ignore
}

free_row_and_copy_row_handle_a_json_member :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Noted);
    exec(db, "insert into noted(id, note) values (1, '{\"title\": \"hello\", \"tags\": [\"a\", \"b\"]}')");
    row, found := find(db, Noted, 1);
    defer free_row(*row);
    expect(found);
    expect_equal(row.note.tags[1], "b");
    err: Sqlite_Error;
    kept: Noted;
    for each(db, Noted, error = *err) {
        it.cache = "a literal";
        kept = copy_row(it);
    }
    defer free_row(*kept);
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(kept.note.title, "hello");
    expect_equal(kept.note.tags[0], "a");
} @test
