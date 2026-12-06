// Vector search with sqlite/vector: exact nearest neighbours with a metadata filter, then an approximate index and how
// to measure what it costs in recall. Runs with no arguments; the "embeddings" are generated.
//   jaic examples/vectors.jai -import_dir .. -exe examples/vectors.bin && examples/vectors.bin
#import "Basic";
#import "Math";
#import "Random";
#import "sqlite";
#import "sqlite/vector";

DIMENSIONS :: 64;

main :: () {
    err := enable_sqlite_vectors();    // Once, before opening connections.
    if err.kind die(err);
    db: Sqlite_Db;
    db, err = open_sqlite(":memory:");
    if err.kind die(err);
    defer close(*db);
    info := vector_info(db);
    print("%\n\n", info);

    // An exact table, with a metadata column to filter on. Cosine suits embeddings.
    err = create_vector_table(db, "notes_vec", .COSINE, .FLAT, "year");
    if err.kind die(err);
    TOPICS :: string.["cooking", "astronomy", "sailing"];
    centres: [TOPICS.count][DIMENSIONS] float32;
    random_seed(7);
    for * centre: centres for * centre.* it.* = random_get_within_range(-1, 1);

    titles: [..] string;
    defer array_free(titles);
    for i: 0..59 {
        topic := i % TOPICS.count;
        v := near(centres[topic], 0.4);
        title := tprint("% note %", TOPICS[topic], i / TOPICS.count + 1);
        array_add(*titles, copy_string(title));
        err = insert_vector(db, "notes_vec", i + 1, v, 2020 + i % 5);
        if err.kind die(err);
    }
    defer for titles free(it);

    query := near(centres[1], 0.4);    // Something about astronomy.
    hits: [] Sqlite_Neighbor;
    hits, err = nearest(db, "notes_vec", query, .{k = 3});
    if err.kind die(err);
    print("Nearest to an astronomy query:\n");
    for hits print("  %  distance %\n", titles[it.rowid - 1], formatFloat(it.distance, trailing_width = 3, zero_removal = .NO));
    array_free(hits);

    hits, err = nearest(db, "notes_vec", query, .{k = 3, filter = "year >= ?"}, 2023);
    if err.kind die(err);
    print("The same, from 2023 on:\n");
    for hits print("  %  (%)\n", titles[it.rowid - 1], query_value(db, int, "select year from notes_vec where rowid = ?", it.rowid));
    array_free(hits);

    // Up to about 100,000 vectors, exact search is fast enough. Beyond that, train an approximate index, and measure
    // its recall on queries like your real ones, as it depends on the data.
    err = create_vector_table(db, "big", .L2, .FLAT);
    if err.kind die(err);
    clusters: [50][DIMENSIONS] float32;
    for * centre: clusters for * centre.* it.* = random_get_within_range(-1, 1);
    insert := prepare(db, "insert into big(rowid, vector) values (?, ?)");
    tx := begin(db);
    for i: 1..20_000 {
        err = exec(insert, i, near(clusters[i % 50], 0.3));
        if err.kind die(err);
    }
    commit(*tx);
    close(*insert);

    queries: [..] float32;
    queries.allocator = temp;
    for 1..50 array_add(*queries, ..near(clusters[it % 50], 0.3));

    start := seconds_since_init();
    err = train_vector_index(db, "big", .{quantizer = .OPQ, code_size = 16, threads = 4});
    if err.kind die(err);
    trained := vector_table_info(db, "big");
    print("\nTrained % buckets of % in %s.\n", trained.buckets, trained.quantizer, formatFloat(seconds_since_init() - start, trailing_width = 1, zero_removal = .NO));

    for options: Sqlite_Nearest_Options.[.{k = 10, nprobe = 0.05}, .{k = 10, nprobe = 0.2}, .{k = 10, nprobe = 0.2, rerank = false}] {
        recall: float64;
        recall, err = vector_recall(db, "big", queries, options);
        if err.kind die(err);
        print("  nprobe %, rerank %: recall@10 %\n", options.nprobe, options.rerank, formatFloat(recall, trailing_width = 2, zero_removal = .NO));
    }
}

// A copy of `centre` with noise added, in temporary storage.
near :: (centre: [DIMENSIONS] float32, spread: float32) -> [] float32 {
    v := NewArray(DIMENSIONS, float32,, temp);
    for * v it.* = centre[it_index] + spread * random_get_within_range(-1, 1);
    return v;
}

die :: (err: Sqlite_Error) {
    print("%\n", error_text(err));
    exit(1);
}
