// The tests of realworld.jai that need vec1, apart so that the rest can do without it. They use helpers.jai and vector_helpers.jai.

Busy_Vector :: struct @table(busy_vectors) { id: s64; @primary_key shade: [3] float32; @vector(3,cos) }

a_vector_write_undoes_itself_when_its_commit_fails :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db, path := blocked_writer(t, "vector.db"); defer close(*db);
    assert(create_table(db, Busy_Vector).kind == .NONE);
    b := block_commits(path);
    row: Busy_Vector;
    row.shade = .[1, 0, 0];
    _, err := insert_id(db, row);
    expect_equal(err.kind, Sqlite_Error_Kind.BUSY);
    unblock_commits(*b);
    expect_nothing_left_open(t, db, path);
    expect_equal(raw_int(db, "select count(*) from busy_vectors"), 0);
    expect_equal(raw_int(db, "select count(*) from busy_vectors_shade"), 0);
} @test

// ---- A delete on a vector model, with its commit blocked ----

a_vector_delete_changes_nothing_when_its_commit_fails :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db, path := blocked_writer(t, "vector_delete.db"); defer close(*db);
    assert(create_table(db, Busy_Vector).kind == .NONE);
    row: Busy_Vector;
    row.shade = .[1, 0, 0];
    id, added := insert_id(db, row);
    expect_equal(added.kind, Sqlite_Error_Kind.NONE, added.message);
    row.id = id.value;

    b := block_commits(path);
    err := delete(db, row);
    expect_equal(err.kind, Sqlite_Error_Kind.BUSY);
    err2 := delete_by_id(db, Busy_Vector, id.value);
    expect_equal(err2.kind, Sqlite_Error_Kind.BUSY);
    unblock_commits(*b);
    expect_nothing_left_open(t, db, path);

    // Both the row and its vector are as they were, seen from another connection, and the delete can be done again.
    again := open_sqlite(path);
    defer close(*again);
    enable_vectors(again);
    expect_equal(raw_int(again, "select count(*) from busy_vectors"), 1);
    expect_equal(raw_int(again, "select count(*) from busy_vectors_shade"), 1);
    err = delete(db, row);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_int(again, "select count(*) from busy_vectors"), 0);
    expect_equal(raw_int(again, "select count(*) from busy_vectors_shade"), 0);
} @test

// ---- A nearest search through a partial row can filter on the rest of the table, with or without @vector_filter ----

Near_Doc :: struct @table(near_docs) {
    id:    s64;           @primary_key
    year:  int;
    shelf: int;           @vector_filter
    spot:  [3] float32;   @vector(3,l2)
}

Near_Spot :: Orm_Partial(Near_Doc, "id, spot");

nearest_through_a_partial_row_filters_on_columns_it_does_not_hold :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db := open_database(":memory:"); defer close(*db);
    assert(create_table(db, Near_Doc).kind == .NONE);
    for 1..5 {
        row: Near_Doc;
        row.id = it;
        row.year = 2000 + it;
        row.shelf = it % 2;
        row.spot = .[cast(float32) it, 0, 0];
        _, err := insert_id(db, row);
        assert(err.kind == .NONE, err.message);
    }
    query := float32.[0, 0, 0];   // The nearest are 1, 2, 3 and so on, at squared distances 1, 4, 9.

    since := 2003;
    late, e1 := nearest_models(db, Near_Spot, .spot, query, k = 2, where = (#code it.year >= since));
    defer free_rows(late);
    expect_equal(e1.kind, Sqlite_Error_Kind.NONE, e1.message);
    expect_equal(late.count, 2);
    expect_equal(late[0].row.id, 3);
    expect_equal(late[1].row.id, 4);
    expect_equal(late[0].distance, 9.0);
    expect_equal(late[0].row.spot[0], 3.0);

    even, e2 := nearest_models(db, Near_Spot, .spot, query, k = 1, where = (#code it.shelf == 0));
    defer free_rows(even);
    expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
    expect_equal(even[0].row.id, 2);

    sql := nearest_models_sql(Near_Spot, .spot, #code it.year > 3);
    expect(contains(sql, "\"year\" > 3"), sql);
} @test
