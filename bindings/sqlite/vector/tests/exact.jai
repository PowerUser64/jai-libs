// Exact search, checked against float64 brute force over the same generated vectors.

exact_search_matches_brute_force :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    d, n := 48, 1500;
    data := make_vectors(n, d, 20, 0x1234_5678_9abc_def1,, temp);
    queries := make_vectors(15, d, 20, 0x0bad_cafe_1234_5671,, temp);

    for metric: Sqlite_Vector_Metric.[.L2, .COSINE] {
        for index: Sqlite_Vector_Index.[.NONE, .FLAT] {
            table := tprint("t_%_%", metric, index);
            ok(create_vector_table(db, table, metric, index));
            fill(db, table, data, d);
            info, err := vector_table_info(db, table);
            ok(err);
            expect(info.metric == metric && info.index == index && !info.approximate && info.dimensions == d, tprint("%", info));
            for q: 0..queries.count / d - 1 {
                query := row(queries, d, q);
                got, nearest_err := nearest(db, table, query, .{k = 10},, temp);
                ok(nearest_err);
                expect_same_neighbors(got, brute_force(data, d, query, 10, metric), tprint("% % query %", metric, index, q));
            }
        }
    }
} @test

distance_functions_match :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    data := make_vectors(40, 33, 3, 0x55aa_55aa_0102_0304,, temp);    // 33: not a multiple of any SIMD width.
    for i: 0..data.count / 33 - 2 {
        a, b := row(data, 33, i), row(data, 33, i + 1);
        l2, l2_err := query_value(db, float64, "select vec1_l2_distance(?, ?)", a, b);
        ok(l2_err);
        expect(close_enough(l2, l2_squared(a, b)), tprint("vec1_l2_distance % vs %", l2, l2_squared(a, b)));
        cos, cos_err := query_value(db, float64, "select vec1_cos_distance(?, ?)", a, b);
        ok(cos_err);
        expect(close_enough(cos, cosine_distance(a, b)), tprint("vec1_cos_distance % vs %", cos, cosine_distance(a, b)));
    }
    // Known values: orthogonal is 1, opposite is 2, and L2 is squared.
    expect_near(query_value(db, float64, "select vec1_cos_distance(?, ?)", float32.[1, 0], float32.[0, 3]), 1, 1.0e-6);
    expect_near(query_value(db, float64, "select vec1_cos_distance(?, ?)", float32.[1, 1], float32.[-2, -2]), 2, 1.0e-6);
    expect_near(query_value(db, float64, "select vec1_l2_distance(?, ?)", float32.[0, 0], float32.[3, 4]), 25, 1.0e-6);
} @test

in_category_3 :: (rowid: int) -> bool { return rowid % 7 == 3; }

// A filter vec1 checks inside the search, and one it can only check afterwards: both must give k matching rows.
metadata_filters_match_filtered_brute_force :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    d, n := 24, 900;
    data := make_vectors(n, d, 8, 0x0123_4567_89ab_cdef,, temp);
    queries := make_vectors(8, d, 8, 0x0fed_cba9_8765_4321,, temp);
    // vec1 streams more rows past a filter on a flat index, but not on "none", where nearest scans instead.
    for index: Sqlite_Vector_Index.[.FLAT, .NONE] {
        table := tprint("items_%", index);
        ok(create_vector_table(db, table, .L2, index, "category"));
        fill(db, table, data, d, with_category = true);
        for q: 0..queries.count / d - 1 {
            query := row(queries, d, q);
            want := brute_force(data, d, query, 6, .L2, in_category_3);
            inside, err := nearest(db, table, query, .{k = 6, filter = "category = ?"}, 3,, temp);
            ok(err);
            expect_same_neighbors(inside, want, tprint("% filter inside the search", index));
            // `category + 0` isn't a plain comparison on the column, so vec1 can't use it inside the search.
            after, err2 := nearest(db, table, query, .{k = 6, filter = "category + 0 = ?"}, 3,, temp);
            ok(err2);
            expect_same_neighbors(after, want, tprint("% filter after the search", index));
        }
    }
} @test

vectors_round_trip_exactly :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    data := make_vectors(5, 7, 2, 0x9999_8888_7777_6666,, temp);
    ok(create_vector_table(db, "v", .COSINE));
    fill(db, "v", data, 7);
    q := prepare(db, "select vector from v where rowid = ?");
    defer close(*q);
    for i: 0..4 {
        ok(bind(q, 1, i + 1));
        back: [7] float32;
        for r: rows(*q) ok(column_vector(r, 0, back));
        ok(q.error);
        for back expect(it == data[i * 7 + it_index], "vector changed on the way through");
    }
} @test

insert_vector_and_metadata :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    ok(create_vector_table(db, "shop", .L2, .FLAT, "in_stock", "price"));
    ok(insert_vector(db, "shop", 10, float32.[0, 0], 1, 250));
    ok(insert_vector(db, "shop", 11, float32.[0.1, 0], 0));            // price left NULL
    ok(insert_vector(db, "shop", 12, float32.[5, 5]));
    expect_equal(query_value(db, int, "select count(*) from shop where price is null"), 2);
    cheap := nearest(db, "shop", float32.[0, 0], .{k = 3, filter = "in_stock = 1 AND price < ?"}, 300,, temp);
    expect(cheap.count == 1 && cheap[0].rowid == 10, tprint("%", cheap));
    // A bare column isn't a comparison vec1 can use inside the search; the count must still be right.
    stocked := nearest(db, "shop", float32.[0, 0], .{k = 1, filter = "in_stock"},, temp);
    expect(stocked.count == 1 && stocked[0].rowid == 10, tprint("%", stocked));
    expect(insert_vector(db, "shop", 13, float32.[1, 1], 1, 2, 3).kind == .RANGE, "too many metadata values");
} @test
