// A trained (approximate) index. Recall is measured two ways: by `vector_recall`, and here against brute force.

// The fraction of the true k nearest that `got` holds, from float64 brute force.
recall_against_brute_force :: (db: Sqlite_Db, table: string, data: [] float32, d: int, queries: [] float32, options: Sqlite_Nearest_Options) -> float64 {
    found, wanted: int;
    for q: 0..queries.count / d - 1 {
        query := row(queries, d, q);
        got, err := nearest(db, table, query, options,, temp);
        ok(err);
        truth := brute_force(data, d, query, options.k, .L2);
        for t: truth for g: got if g.rowid == t.rowid { found += 1; break; }
        wanted += truth.count;
    }
    return cast(float64) found / cast(float64) wanted;
}

trained_index_finds_neighbours_and_reranking_matters :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    d, n, nq := 32, 8000, 40;
    // Queries are held out: drawn like the data, never inserted.
    everything := make_vectors(n + nq, d, 40, 0x7777_1234_1111_0001,, temp);
    data := everything;
    data.count = n * d;
    queries: [] float32;
    queries.data = everything.data + n * d;
    queries.count = nq * d;

    ok(create_vector_table(db, "ann", .L2));
    fill(db, "ann", data, d);
    exact_recall, exact_err := vector_recall(db, "ann", queries, .{k = 10});
    ok(exact_err);
    expect(exact_recall == 1, tprint("an exact table's recall is %", exact_recall));

    ok(train_vector_index(db, "ann", .{quantizer = .OPQ, code_size = 8, threads = 2}));
    info, err := vector_table_info(db, "ann");
    ok(err);
    expect(info.index == .TRAINED && info.approximate && info.metric == .L2 && info.quantizer == .OPQ, tprint("%", info));
    expect(info.buckets == 89, tprint("buckets: % (the square root of 8000 is 89.4)", info.buckets));

    // Search half the buckets, so that what's missed is down to the compressed codes, which reranking fixes.
    reranked := Sqlite_Nearest_Options.{k = 10, nprobe = 0.5, candidates = 200};
    raw := reranked;
    raw.rerank = false;

    recall_reranked, recall_err := vector_recall(db, "ann", queries, reranked);
    ok(recall_err);
    recall_raw, raw_err := vector_recall(db, "ann", queries, raw);
    ok(raw_err);
    print("    recall@10 on generated clusters: % reranked, % from the codes alone\n", recall_reranked, recall_raw);

    // vector_recall agrees with an independent count.
    expect_near(recall_reranked, recall_against_brute_force(db, "ann", data, d, queries, reranked), 1.0e-9);
    expect_near(recall_raw, recall_against_brute_force(db, "ann", data, d, queries, raw), 1.0e-9);

    // The control: 8-byte codes for 32 floats lose enough that ranking by them alone misses neighbours. Reranking the
    // candidates by true distance must find clearly more, and nearly all, on data this well clustered.
    expect(recall_raw < 0.9, tprint("the codes alone found %, so this data doesn't test reranking", recall_raw));
    expect(recall_reranked >= 0.95, tprint("reranked recall %", recall_reranked));
    expect(recall_reranked > recall_raw + 0.05, tprint("reranking gave % against %", recall_reranked, recall_raw));

    // Reranked distances are true distances, nearest first.
    query := row(queries, d, 0);
    got, nearest_err := nearest(db, "ann", query, reranked,, temp);
    ok(nearest_err);
    expect(got.count == 10, "10 neighbours");
    for got {
        expect(close_enough(it.distance, l2_squared(row(data, d, cast(int) it.rowid - 1), query)), tprint("row % distance %", it.rowid, it.distance));
        if it_index expect(got[it_index - 1].distance <= it.distance, "nearest first");
    }

    // Writes after training go into the index too.
    near := float32.[];
    extra := NewArray(d, float32,, temp);
    for * extra it.* = query[it_index] + 0.001;
    ok(insert_vector(db, "ann", 100000, extra));
    after := nearest(db, "ann", query, reranked,, temp);
    expect(after.count && after[0].rowid == 100000, tprint("a vector added after training: %", after));
    ok(exec(db, "delete from ann where rowid = 100000"));
    gone := nearest(db, "ann", query, reranked,, temp);
    for gone expect(it.rowid != 100000, "deleted row returned");
} @test

training_keeps_cosine :: (t: *Test) {
    db := vector_db();
    defer close(*db);
    d := 16;
    data := make_vectors(2000, d, 10, 0x4242_4242_1111_2222,, temp);
    ok(create_vector_table(db, "c", .COSINE, .NONE));
    fill(db, "c", data, d);
    ok(train_vector_index(db, "c", .{buckets = 16, quantizer = .PQ, sample = 1000}));
    info, err := vector_table_info(db, "c");
    ok(err);
    expect(info.metric == .COSINE && info.index == .TRAINED && info.buckets == 16 && info.quantizer == .PQ, tprint("%", info));
    query := row(data, d, 5);
    got := nearest(db, "c", query, .{k = 3, nprobe = 1.0},, temp);    // Every bucket: only the codes are approximate.
    expect(got.count == 3, "3 neighbours");
    for got expect(close_enough(it.distance, cosine_distance(row(data, d, cast(int) it.rowid - 1), query)), "true cosine distance");
} @test
