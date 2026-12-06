// Writes, transactions and files.

delete_is_undone_by_rollback :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    d := 16;
    data := make_vectors(300, d, 4, 0x1111_2222_3333_4444,, temp);
    ok(create_vector_table(db, "m", .L2));
    fill(db, "m", data, d);
    query := row(make_vectors(1, d, 4, 0x5555_6666_7777_8888,, temp), d, 0);
    best := brute_force(data, d, query, 2, .L2);

    tx, err := begin(db);
    ok(err);
    ok(exec(db, "delete from m where rowid = ?", best[0].rowid));
    inside := nearest(db, "m", query, .{k = 1},, temp);
    expect(inside.count == 1 && inside[0].rowid == best[1].rowid, tprint("after the delete: %", inside));
    ok(rollback(*tx));
    after := nearest(db, "m", query, .{k = 1},, temp);
    expect(after.count == 1 && after[0].rowid == best[0].rowid, tprint("after the rollback: %", after));
    expect_equal(query_value(db, int, "select count(*) from m"), 300);
} @test

update_moves_a_vector :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    ok(create_vector_table(db, "u", .L2));
    ok(insert_vector(db, "u", 1, float32.[0, 0, 0]));
    ok(insert_vector(db, "u", 2, float32.[10, 10, 10]));
    ok(exec(db, "update u set vector = ? where rowid = 2", float32.[0.5, 0, 0]));
    got := nearest(db, "u", float32.[0.4, 0, 0], .{k = 1},, temp);
    expect(got.count == 1 && got[0].rowid == 2 && close_enough(got[0].distance, 0.01), tprint("%", got));
} @test

file_database_survives_reopening :: (t: *Test) {
    path := scratch_path("vectors.db");
    defer remove_database(path);
    d := 20;
    data := make_vectors(400, d, 6, 0xaaaa_bbbb_cccc_dddd,, temp);
    query := row(make_vectors(1, d, 6, 0x1234_1234_1234_1234,, temp), d, 0);
    assert(enable_sqlite_vectors().kind == .NONE);
    {
        db, err := open_sqlite(path);
        ok(err);
        defer close(*db);
        ok(create_vector_table(db, "f", .COSINE, .FLAT, "category"));
        fill(db, "f", data, d, with_category = true);
    }
    db, err := open_sqlite(path);
    ok(err);
    defer close(*db);
    got, nearest_err := nearest(db, "f", query, .{k = 5},, temp);
    ok(nearest_err);
    expect_same_neighbors(got, brute_force(data, d, query, 5, .COSINE), "after reopening");
    check, check_err := query_value(db, string, "pragma integrity_check",, temp);
    ok(check_err);
    expect_equal(check, "ok");
    info := vector_table_info(db, "f");
    expect(info.metric == .COSINE && info.index == .FLAT && info.dimensions == d, tprint("%", info));
} @test
