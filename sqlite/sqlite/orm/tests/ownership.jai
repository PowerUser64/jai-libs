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
    expect_equal(err.code, Sqlite_Code.OK);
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
        expect_equal(err.code, Sqlite_Code.OK);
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
    expect_equal(err.code, Sqlite_Code.OK);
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
    expect_equal(err.code, Sqlite_Code.OK);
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
    expect_equal(err.code, Sqlite_Code.MISMATCH);
    expect_equal(rows.count, 0);    // And the tracking allocator finds no leak of the first two.
} @test

error_messages_are_temporary :: (t: *Test) {
    db := memory_db(); defer close(*db);
    _, err := select(db, Person);
    expect(contains(err.message, "no such table"));
    // Nothing to free: a leak here would fail the test.
} @test
