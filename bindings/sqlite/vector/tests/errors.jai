// What's refused, and that the refusals say why.

bad_vectors_are_refused :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    ok(create_vector_table(db, "e", .L2));
    ok(insert_vector(db, "e", 1, float32.[1, 2, 3]));

    short := insert_vector(db, "e", 2, float32.[1, 2]);
    expect(short.kind != .NONE, "a vector of the wrong length was stored");
    print("    wrong length: %\n", error_text(short));
    zero: float32 = 0;
    infinite := float32.[1, 2, 0];
    infinite[2] = 1 / zero;
    inf_err := insert_vector(db, "e", 3, infinite);
    expect(inf_err.kind != .NONE, "an infinity was stored");
    print("    infinity: %\n", error_text(inf_err));
    not_a_number := float32.[1, 2, 0];
    not_a_number[1] = zero / zero;
    nan_err := insert_vector(db, "e", 4, not_a_number);
    expect(nan_err.kind != .NONE, "a NaN was stored");
    expect_equal(query_value(db, int, "select count(*) from e"), 1);

    wrong_query, query_err := nearest(db, "e", float32.[1, 2], .{k = 1},, temp);
    expect(query_err.kind != .NONE && wrong_query.count == 0, "a query of the wrong length ran");
    print("    query of the wrong length: %\n", error_text(query_err));
    bad_query, bad_err := nearest(db, "e", infinite, .{k = 1},, temp);
    expect(bad_err.kind != .NONE && bad_query.count == 0, "a non-finite query ran");
} @test

bad_arguments_are_refused :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    expect_equal(create_vector_table(db, "x", index = .TRAINED).kind, Sqlite_Error_Kind.RANGE);
    expect_equal(create_vector_table(db, "").kind, Sqlite_Error_Kind.RANGE);
    for string.["distance", "rowid", "Vector", "has space", "9lives", "a=b", ""] {
        expect_equal(create_vector_table(db, "x", .L2, .FLAT, it).kind, Sqlite_Error_Kind.RANGE, it);
    }
    expect_equal(query_value(db, int, "select count(*) from sqlite_schema"), 0);    // Nothing half made.

    ok(create_vector_table(db, "x"));
    second := create_vector_table(db, "x");
    expect(second.kind == .ERROR && contains(second.message, "already exists"), error_text(second));
    expect_equal(nearest(db, "x", float32.[1], .{k = 0},, temp).count, 0);
    _, k_err := nearest(db, "x", float32.[1], .{k = 0},, temp);
    expect_equal(k_err.kind, Sqlite_Error_Kind.RANGE);

    exec(db, "create table plain(a)");
    _, plain_err := vector_table_info(db, "plain");
    expect(plain_err.kind == .ERROR && contains(plain_err.message, "not a vec1 table"), error_text(plain_err));
    _, missing_err := nearest(db, "missing", float32.[1], .{},, temp);
    expect(missing_err.kind == .ERROR && contains(missing_err.message, "missing"), error_text(missing_err));

    ok(insert_vector(db, "x", 1, float32.[1, 2]));
    _, recall_err := vector_recall(db, "x", float32.[1, 2, 3], .{k = 1});
    expect_equal(recall_err.kind, Sqlite_Error_Kind.RANGE);
} @test

zero_values_fail_clearly :: (t: *Test) {
    db: Sqlite_Db;
    expect_equal(enable_vectors(db).kind, Sqlite_Error_Kind.MISUSE);
    _, info_err := vector_info(db);
    expect_equal(info_err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(create_vector_table(db, "z").kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(insert_vector(db, "z", 1, float32.[1]).kind, Sqlite_Error_Kind.MISUSE);
    _, table_err := vector_table_info(db, "z");
    expect_equal(table_err.kind, Sqlite_Error_Kind.MISUSE);
    hits, nearest_err := nearest(db, "z", float32.[1]);
    expect(nearest_err.kind == .MISUSE && hits.count == 0, "nearest on a zero connection");
    expect_equal(train_vector_index(db, "z").kind, Sqlite_Error_Kind.MISUSE);
    _, recall_err := vector_recall(db, "z", float32.[1]);
    expect_equal(recall_err.kind, Sqlite_Error_Kind.MISUSE);

    // A closed connection is a zero one, and closing twice is fine.
    open := vector_db();
    close(*open);
    close(*open);
    expect_equal(create_vector_table(open, "z").kind, Sqlite_Error_Kind.MISUSE);

    // Zero options: k of 0 is refused rather than returning nothing silently.
    live := vector_db();
    defer close(*live);
    ok(create_vector_table(live, "z"));
    options: Sqlite_Nearest_Options;
    memset(*options, 0, size_of(Sqlite_Nearest_Options));
    _, zero_err := nearest(live, "z", float32.[1], options);
    expect_equal(zero_err.kind, Sqlite_Error_Kind.RANGE);
} @test

enabling_twice_is_fine :: (t: *Test) {
    ok(enable_sqlite_vectors());
    ok(enable_sqlite_vectors());
    db := vector_db();
    defer close(*db);
    ok(enable_vectors(db));
    ok(enable_vectors(db));
    ok(create_vector_table(db, "twice"));
    ok(insert_vector(db, "twice", 1, float32.[1, 0]));
    got := nearest(db, "twice", float32.[1, 0], .{k = 1},, temp);
    expect(got.count == 1 && got[0].rowid == 1, "works after enabling again");
} @test
