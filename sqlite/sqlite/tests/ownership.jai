// Who owns what the query_* procedures return. The test runner's tracking allocator fails any of these on a leak, so a
// passing test also proves that the free calls release everything.
#import "Flat_Pool";

Counting :: struct { allocations: int; inner: Allocator; }

counting_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    state := cast(*Counting) data;
    if mode == .ALLOCATE || mode == .RESIZE state.allocations += 1;
    return state.inner.proc(mode, size, old_size, old_memory, state.inner.data);
}

Owned_Person :: struct { name: string; photo: [] u8; age: int; extra: Sqlite_Value; }

owned_people_db :: () -> Sqlite_Db {
    db := memory_db();
    exec(db, "create table people(name, photo, age, extra); insert into people values ('Ada', x'0102', 36, 'long'), ('Alan', x'03', 41, 1)");
    return db;
}

query_results_come_from_the_context_allocator :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    wrapped := Allocator.{counting_proc, *counter};

    text: string;
    {
        push_allocator(wrapped);
        text = query_value(db, string, "select name from people order by age");
    }
    expect(counter.allocations > 0);
    expect_equal(text, "Ada");
    {
        push_allocator(wrapped);
        free(text);
    }

    counter.allocations = 0;
    all: [] Owned_Person;
    {
        push_allocator(wrapped);
        all = query_all(db, Owned_Person, "select name, photo, age, extra from people order by age");
    }
    expect(counter.allocations >= 5);    // The array, two names, two photos and a text value.
    {
        push_allocator(wrapped);
        free_rows(all);
    }
} @test

comma_comma_temp_allocates_only_in_temp :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    {
        push_allocator(Allocator.{counting_proc, *counter});
        all := query_all(db, Owned_Person, "select name, photo, age, extra from people order by age",, temp);
        expect_equal(all[1].name, "Alan");
        one := query_row(db, Owned_Person, "select name, photo, age, extra from people order by age",, temp);
        expect_equal(one.name, "Ada");
        text := query_value(db, string, "select name from people order by age",, temp);
        expect_equal(text, "Ada");
    }
    expect_equal(counter.allocations, 0);
} @test

numbers_allocate_nothing :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    counter: Counting;
    counter.inner = context.allocator;
    {
        push_allocator(Allocator.{counting_proc, *counter});
        expect_equal(query_value(db, int, "select age from people order by age"), 36);
    }
    expect_equal(counter.allocations, 0);
} @test

results_survive_a_temporary_storage_reset :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    all := query_all(db, Owned_Person, "select name, photo, age, extra from people order by age");
    defer free_rows(all);
    row := query_row(db, Owned_Person, "select name, photo, age, extra from people order by age");
    defer free_row(*row);
    text := query_value(db, string, "select name from people order by age");
    defer free(text);
    blob := query_value(db, [] u8, "select photo from people order by age");
    defer array_free(blob);
    value := query_value(db, Sqlite_Value, "select extra from people order by age");
    defer free_row(*value);

    reset_temporary_storage();
    for 1..64 talloc(4096);    // Overwrite what temporary storage held.
    exec(db, "update people set name = 'gone', photo = x'ff', extra = 'gone'");

    expect_equal(all[0].name, "Ada");
    expect_equal(all[0].extra.text, "long");
    expect_equal(all[1].photo[0], cast(u8) 3);
    expect_equal(row.name, "Ada");
    expect_equal(text, "Ada");
    expect_equal(blob[1], cast(u8) 2);
    expect_equal(value.text, "long");
} @test

pool_results_read_after_a_temporary_reset_and_reset_cleanly :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    pool: Flat_Pool;
    defer fini(*pool);
    page := Allocator.{flat_pool_allocator_proc, *pool};
    all := query_all(db, Owned_Person, "select name, photo, age, extra from people order by age",, allocator = page);
    expect(pool.current_point != pool.memory_base);
    reset_temporary_storage();
    expect_equal(all[1].name, "Alan");
} @test

a_failed_query_all_frees_what_it_read_and_returns_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "fail_on_three", (call: *Sqlite_Function_Call, x: int) -> string {
        if x == 3 set_error(call, "three");
        return "kept for a while";
    });
    exec(db, "create table n(x); insert into n values (1), (2), (3)");
    N :: struct { label: string; }
    rows, err := query_all(db, N, "select fail_on_three(x) as label from n order by x");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(err.message, "three");
    expect_equal(rows.count, 0);    // And the tracking allocator finds no leak of the first two.
} @test

With_Default :: struct { name := "a default"; age: int; note := "kept"; }

a_failed_query_row_is_safe_to_free :: (t: *Test) {
    db := memory_db(); defer close(*db);
    row, err := query_row(db, With_Default, "select 'x' as name where 0");
    defer free_row(*row);
    expect_equal(err.kind, Sqlite_Error_Kind.DONE);
    expect_equal(row.name, "");

    bad, bad_err := query_row(db, With_Default, "nonsense");
    defer free_row(*bad);
    expect_equal(bad_err.kind, Sqlite_Error_Kind.ERROR);
} @test

defaults_a_row_kept_are_owned_too :: (t: *Test) {
    db := memory_db(); defer close(*db);
    row := query_row(db, With_Default, "select 'x' as name");
    defer free_row(*row);
    expect_equal(row.name, "x");
    expect_equal(row.note, "kept");    // A literal, until copied: freeing it would crash.
    all := query_all(db, With_Default, "select 'y' as name");
    defer free_rows(all);
    expect_equal(all[0].note, "kept");
} @test

free_row_is_safe_twice_and_on_empty :: (t: *Test) {
    db := owned_people_db(); defer close(*db);
    row := query_row(db, Owned_Person, "select name, photo, age, extra from people order by age");
    free_row(*row);
    free_row(*row);
    expect_equal(row.name, "");
    expect_equal(row.photo.count, 0);
    empty: Owned_Person;
    free_row(*empty);
    none: [] Owned_Person;
    free_rows(none);
} @test

Nested_Row :: struct {
    name: string;
    inner: struct { label: string; n: int; };
    tags: [] string;
    fixed: [2] string;
    grown: [..] string;
    cached: string; @ignore
}

copy_row_is_deep_and_leaves_ignored_members_alone :: (t: *Test) {
    source: Nested_Row;
    source.name = "name";
    source.inner.label = "label";
    tags := string.["a", "b"];
    source.tags = tags;
    source.fixed[1] = "fixed";
    array_add(*source.grown, "grown");
    defer array_free(source.grown);
    source.cached = "a literal";

    kept := copy_row(source);
    expect(kept.name.data != source.name.data);
    expect(kept.inner.label.data != source.inner.label.data);
    expect(kept.tags.data != source.tags.data);
    expect(kept.tags[1].data != tags[1].data);
    expect(kept.fixed[1].data != source.fixed[1].data);
    expect(kept.grown.data != source.grown.data);
    expect_equal(kept.tags[1], "b");
    expect_equal(kept.grown[0], "grown");
    expect(kept.cached.data == source.cached.data);

    free_row(*kept);
    expect_equal(kept.name, "");
    expect_equal(kept.tags.count, 0);
    expect_equal(kept.grown.count, 0);
    expect_equal(kept.cached, "a literal");
} @test

row_as_never_reads_an_ignored_member :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Row :: struct { name: string; cached := "mine"; @ignore }
    row := query_row(db, Row, "select 'x' as name, 'theirs' as cached");
    defer free_row(*row);
    expect_equal(row.cached, "mine");
} @test
