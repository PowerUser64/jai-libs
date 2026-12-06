// Vector search for the sqlite binding, with vec1, the SQLite project's own extension: tables of float32 vectors and
// nearest-neighbour queries, exact or through a trained approximate index.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/vector";
//
// main :: () {
//     assert(enable_sqlite_vectors().kind == .NONE);    // Once, before opening connections.
//     db := open_sqlite(":memory:");
//     defer close(*db);
//
//     assert(create_vector_table(db, "docs_vec", metric = .COSINE).kind == .NONE);
//     insert_vector(db, "docs_vec", 1, float32.[1, 0, 0]);
//     insert_vector(db, "docs_vec", 2, float32.[0, 1, 0]);
//
//     hits, err := nearest(db, "docs_vec", float32.[0.9, 0.2, 0], .{k = 1});
//     defer array_free(hits);
//     assert(err.kind == .NONE && hits[0].rowid == 1);
// }
// ```
//
// A vector is an array of float32, stored as a BLOB of its bytes; `sqlite` binds `[] float32`, `[N] float32` and
// `[..] float32` that way, and `column_vector` reads one back. Distances are vec1's: L2 is the *squared* Euclidean
// distance, and cosine is 1 minus the cosine similarity, from 0 to 2.
//
// vec1 is version 0.8. Its file format and SQL may still change, so keep the vectors you put in reproducible, and treat
// a database file holding vec1 tables as trusted input. It has float32 vectors only, L2 and cosine only, and no dot
// product, integer or bit vectors, or partition keys.
//
// Memory: vec1 allocates through SQLite, with `malloc`, not `context.allocator`. Results you ask for ([nearest]) come
// from `context.allocator`; text for display ([vector_info], error messages) is in temporary storage.
//
// Importing this costs nothing unless you call [enable_sqlite_vectors] or [enable_vectors]: a program that never does
// links none of vec1. To reach the raw API, write `C :: #import "sqlite/c";`, where vec1's entry point is `C.vec1_init`.

// ---- Turning it on ------------------------------------------------------------------------------------------------

// Makes vec1 available on every connection this process opens from now on. Connections already open don't get it: see
// [enable_vectors]. Safe to call more than once. It applies to the whole process, so call it at startup.
enable_sqlite_vectors :: () -> Sqlite_Error {
    rc := C.auto_extension(cast(() -> void #c_call) C.vec1_init);
    if rc != C.OK return vector_error(.ERROR, tprint("could not register vec1 (SQLite result %)", rc));
    return .{};
}

// Makes vec1 available on one connection that is already open. Safe to call more than once.
enable_vectors :: (db: Sqlite_Db) -> Sqlite_Error {
    if !db.handle return closed();
    message: *u8;
    rc := C.vec1_init(db.handle, *message, null);
    if rc == C.OK return .{};
    text := ifx message then copy_string(to_string(message),, temp) else "could not register vec1";
    if message C.free(message);
    return vector_error(.ERROR, text);
}

// vec1's description of itself, in temporary storage: "version 0.8 (AVX2, multi-threaded)". It names the code it chose
// for this processor: AVX2 or scalar on x64, NEON on arm64.
vector_info :: (db: Sqlite_Db) -> string, Sqlite_Error {
    text, err := query_value(db, string, "SELECT vec1_info()",, temp);
    return text, hint(err);
} @UseResult

// ---- Tables -------------------------------------------------------------------------------------------------------

// How distance is measured. L2 is the squared Euclidean distance; cosine is 1 minus the cosine similarity.
Sqlite_Vector_Metric :: enum u8 {
    L2;
    COSINE;
}

// How a vector table finds neighbours.
Sqlite_Vector_Index :: enum u8 {
    NONE;       // Exact, scanning one row per vector. The simplest; fine for a few thousand.
    FLAT;       // Exact, scanning vectors packed together, about twice as fast. The usual choice, up to about 100,000.
    TRAINED;    // Approximate, through buckets and compressed codes from [train_vector_index]. For more than that.
}

// What [vector_table_info] reports about a table.
Sqlite_Vector_Table :: struct {
    metric: Sqlite_Vector_Metric;
    index: Sqlite_Vector_Index;
    approximate: bool;        // The index holds compressed codes, so its distances are estimates and [nearest] reranks.
    buckets: int;             // For a trained index.
    quantizer: Sqlite_Vector_Quantizer;
    code_size: int;           // Bytes per compressed vector; 0 when they aren't compressed.
    dimensions: int;          // Floats per vector, or 0 while the table is empty.
    vector_column: string;    // In temporary storage.
}

// Creates a vec1 table called `name`, with a column `vector` and the metadata columns given. Metadata columns hold any
// value, and a [nearest] filter on them is applied inside the search. Their names are letters, digits and underscores,
// and can't be `rowid`, `distance`, `cmd`, `arg` or `vector`. A table's vectors all have the length of the first.
//
// It fails, creating nothing, if a table of that name exists, or if vectors aren't enabled on this connection.
//
// ```jai
// #import "sqlite";
// #import "sqlite/vector";
//
// main :: () {
//     assert(enable_sqlite_vectors().kind == .NONE);
//     db := open_sqlite(":memory:");
//     defer close(*db);
//     assert(create_vector_table(db, "items", .L2, .FLAT, "category", "price").kind == .NONE);
//     assert(insert_vector(db, "items", 7, float32.[1, 2], 3, 9.5).kind == .NONE);
//     assert(query_value(db, int, "select category from items where rowid = 7") == 3);
// }
// ```
create_vector_table :: (db: Sqlite_Db, name: string, metric := Sqlite_Vector_Metric.COSINE, index := Sqlite_Vector_Index.FLAT, metadata: ..string) -> Sqlite_Error {
    if !db.handle return closed();
    if index == .TRAINED return vector_error(.RANGE, "create_vector_table: a table starts exact, with .NONE or .FLAT; train it later with train_vector_index");
    if !name return vector_error(.RANGE, "create_vector_table: the table needs a name");
    columns: String_Builder;
    columns.allocator = temp;
    append(*columns, "vector");
    for metadata {
        problem := metadata_name_problem(it);
        if problem return vector_error(.RANGE, tprint("create_vector_table: metadata column \"%\" %", it, problem));
        print_to_builder(*columns, ", %", it);
    }
    config := tprint("{index:\"%\", distance:\"%\"}", ifx index == .FLAT then "flat" else "none", metric_word(metric));

    err := savepoint(db, "sqlite_vector_create");
    if err.kind return err;
    err = exec(db, tprint("CREATE VIRTUAL TABLE % USING vec1(%)", quoted(name), builder_to_string(*columns,, temp)));
    if !err.kind err = exec(db, tprint("INSERT INTO %(cmd, arg) VALUES ('rebuild', ?)", quoted(name)), config);
    if err.kind {
        rollback_to_savepoint(db, "sqlite_vector_create");
        release_savepoint(db, "sqlite_vector_create");
        return hint(err);
    }
    return release_savepoint(db, "sqlite_vector_create");
}

// Adds one vector with this rowid, and values for the table's metadata columns in order; any left out are NULL. A vector
// of the wrong length, or holding an infinity or NaN, is refused. For many rows, prepare the INSERT yourself and
// `bind` each vector, or `bind_static` to skip the copy.
insert_vector :: (db: Sqlite_Db, table: string, rowid: s64, vector: [] float32, metadata: ..Any) -> Sqlite_Error {
    if !db.handle return closed();
    names, err := column_names(db, table);
    if err.kind return err;
    if metadata.count > names.count - 1 {
        return vector_error(.RANGE, tprint("insert_vector: % has % metadata columns, and got % values", table, names.count - 1, metadata.count));
    }
    sql: String_Builder;
    sql.allocator = temp;
    print_to_builder(*sql, "INSERT INTO %(rowid", quoted(table));
    for 0..metadata.count print_to_builder(*sql, ", %", quoted(names[it]));
    append(*sql, ") VALUES (?, ?");
    for metadata append(*sql, ", ?");
    append(*sql, ")");
    args: [..] Any;
    args.allocator = temp;
    array_add(*args, rowid, vector);
    array_add(*args, ..metadata);
    return hint(exec(db, builder_to_string(*sql,, temp), ..args));
}

// What vec1 says about a table in the main database: its metric, its index, and whether its distances are estimates.
vector_table_info :: (db: Sqlite_Db, table: string) -> Sqlite_Vector_Table, Sqlite_Error {
    info: Sqlite_Vector_Table;
    if !db.handle return info, closed();
    // vec1cat lists the vec1 tables this connection has opened, so open it first.
    names, err := column_names(db, table);
    if err.kind return info, err;
    info.vector_column = names[0];

    Model :: struct { index: string; distance: string; buckets: int; code_size: int; quantizer: string; }
    model: Model;
    model, err = query_row(db, Model, MODEL_SQL, table,, temp);
    if err.kind == .DONE return info, vector_error(.ERROR, tprint("% is not a vec1 table", table));
    if err.kind return info, hint(err);

    info.metric = ifx model.distance == "cos" then Sqlite_Vector_Metric.COSINE else .L2;
    if model.index == {
        case "flat";    info.index = .FLAT;
        case "trained"; info.index = .TRAINED;
        case;           info.index = .NONE;
    }
    info.buckets = model.buckets;
    info.code_size = model.code_size;
    if model.quantizer == {
        case "opq"; info.quantizer = .OPQ;
        case "pq";  info.quantizer = .PQ;
        case "bq";  info.quantizer = .BQ;
        case;       info.quantizer = .NONE;
    }
    info.approximate = info.index == .TRAINED && info.code_size > 0;
    bytes: int;
    bytes, err = query_value(db, int, tprint("SELECT coalesce((SELECT length(%) FROM % LIMIT 1), 0)", quoted(info.vector_column), quoted(table)));
    if err.kind return info, err;
    info.dimensions = bytes / size_of(float32);
    return info, .{};
}

// ---- Queries ------------------------------------------------------------------------------------------------------

// One result of [nearest]: a row of the vector table, and its distance from the query, by the table's metric.
Sqlite_Neighbor :: struct {
    rowid: s64;
    distance: float64;
}

// How [nearest] searches. The defaults suit an exact table; `nprobe` and `candidates` only matter for a trained one.
Sqlite_Nearest_Options :: struct {
    k := 10;                  // How many neighbours you want.
    filter := "";             // An SQL condition on metadata columns, such as "category = ? AND price < ?", with its
                              // values passed after the options. Only rows matching it are counted towards `k`.
    rerank := true;           // On an approximate index, fetch `candidates`, then keep the `k` nearest by true distance.
    candidates := 0;          // 0 means 10 * k.
    nprobe: float64 = 0;      // How many buckets to search: a fraction below 1, a count from 1. 0 keeps vec1's 0.05.
}

// The `k` nearest rows of a vector table to `query`, nearest first, in `context.allocator`: free them with `array_free`.
//
// On an exact table (index `.NONE` or `.FLAT`) the answer and its distances are exact. On a trained table with
// compressed codes the index only estimates distances, so by default this asks it for more candidates and reorders them
// by true distance, and the distances returned are true ones; the answer can still miss a neighbour the index didn't
// propose. Measure that with [vector_recall].
//
// A `filter` uses only the table's metadata columns. vec1 checks a comparison (`=`, `<`, `IS NULL`...) on a metadata
// column inside the search; anything else, such as a bare `in_stock`, is checked afterwards, and the search then
// carries on past `k` rows until it has `k` that match, so the count stays right either way. (vec1 can't carry on
// like that on an index of `.NONE`, so a filtered search there compares every row directly, which is what that index
// does anyway.)
//
// ```jai
// #import "Basic";
// #import "Math";
// #import "sqlite";
// #import "sqlite/vector";
//
// main :: () {
//     assert(enable_sqlite_vectors().kind == .NONE);
//     db := open_sqlite(":memory:");
//     defer close(*db);
//     create_vector_table(db, "points", .L2, .FLAT, "colour");
//     insert_vector(db, "points", 1, float32.[0, 0], "red");
//     insert_vector(db, "points", 2, float32.[1, 0], "blue");
//     insert_vector(db, "points", 3, float32.[3, 0], "red");
//
//     near := nearest(db, "points", float32.[0.9, 0], .{k = 2},, temp);
//     assert(near.count == 2 && near[0].rowid == 2 && near[1].rowid == 1);
//
//     red := nearest(db, "points", float32.[0.9, 0], .{k = 1, filter = "colour = ?"}, "red",, temp);
//     assert(red[0].rowid == 1 && abs(red[0].distance - 0.81) < 1.0e-6);    // L2 is squared.
// }
// ```
nearest :: (db: Sqlite_Db, table: string, query: [] float32, options := Sqlite_Nearest_Options.{}, filter_arguments: ..Any) -> [] Sqlite_Neighbor, Sqlite_Error {
    none: [] Sqlite_Neighbor;
    if !db.handle return none, closed();
    if options.k < 1 return none, vector_error(.RANGE, "nearest: k must be at least 1");
    info, err := vector_table_info(db, table);
    if err.kind return none, err;
    sql := nearest_sql(table, info, options);
    args: [..] Any;
    args.allocator = temp;
    array_add(*args, query);
    array_add(*args, ..filter_arguments);
    rows: [] Sqlite_Neighbor;
    rows, err = query_all(db, Sqlite_Neighbor, sql, ..args);
    return rows, hint(err);
}

// ---- Approximate search -------------------------------------------------------------------------------------------

// How a trained index compresses vectors.
Sqlite_Vector_Quantizer :: enum u8 {
    NONE;    // Full vectors in each bucket: distances are exact, but only the buckets searched are seen.
    PQ;      // Product quantization, for descriptors like SIFT.
    OPQ;     // Optimized product quantization: slower to train, usually better for embeddings from a neural network.
    BQ;      // Binary quantization: the quickest to train.
}

// How [train_vector_index] builds an index.
Sqlite_Train_Options :: struct {
    buckets := 0;                           // 0 picks the square root of the row count.
    quantizer := Sqlite_Vector_Quantizer.OPQ;
    code_size := 0;                         // Bytes per compressed vector. 0 is vec1's default: 32 for OPQ, dims / 8 for PQ and BQ.
    sample := 0;                            // Train on about this many random rows. 0 trains on them all.
    threads := 1;                           // Threads for training, including this one.
}

// Trains an approximate index on the table's current vectors and rebuilds the table to use it, keeping its metric.
// Afterwards, [nearest] is fast but approximate, and you should measure its recall with [vector_recall] on queries like
// your real ones: it depends heavily on the data. Train on vectors like the ones you'll add, and train again when they
// change. Up to about 100,000 vectors, an exact `.FLAT` table is usually fast enough, and needs none of this.
//
// Training takes seconds to minutes, and holds a write transaction for the rebuild.
train_vector_index :: (db: Sqlite_Db, table: string, options := Sqlite_Train_Options.{}) -> Sqlite_Error {
    if !db.handle return closed();
    info, err := vector_table_info(db, table);
    if err.kind return err;
    rows: int;
    rows, err = query_value(db, int, tprint("SELECT count(*) FROM %", quoted(table)));
    if err.kind return err;
    buckets := options.buckets;
    if buckets == 0 buckets = clamp(cast(int) sqrt(cast(float64) rows), 2, 65536);

    json: String_Builder;
    json.allocator = temp;
    print_to_builder(*json, "{distance:\"%\", nbucket:%, quantizer:\"%\", nthread:%", metric_word(info.metric), buckets, quantizer_word(options.quantizer), max(options.threads, 1));
    if options.code_size > 0 print_to_builder(*json, ", codesize:%", options.code_size);
    append(*json, "}");
    sample := "";
    if options.sample > 0 && options.sample < rows {
        sample = tprint(" WHERE abs(random()) / 9223372036854775807.0 * % < %", rows, options.sample);
    }
    model: [] u8;
    model, err = query_value(db, [] u8, tprint("SELECT vec1_train(%1, ?) FROM %2%3", quoted(info.vector_column), quoted(table), sample), builder_to_string(*json,, temp),, temp);
    if err.kind return hint(err);
    return hint(exec(db, tprint("INSERT INTO %(cmd, arg) VALUES ('rebuild', ?)", quoted(table)), model));
}

// The fraction of the true `options.k` nearest neighbours that [nearest] finds with these options, averaged over
// `queries`: 1 is perfect. `queries` holds query vectors one after another, each as long as the table's. The truth comes
// from comparing every row with the distance function directly, whatever the index, so this is slow on a big table.
//
// Use queries like real ones, and not rows of the table itself, which an index finds too easily.
vector_recall :: (db: Sqlite_Db, table: string, queries: [] float32, options := Sqlite_Nearest_Options.{}, filter_arguments: ..Any) -> recall: float64, Sqlite_Error {
    if !db.handle return 0, closed();
    if options.k < 1 return 0, vector_error(.RANGE, "vector_recall: k must be at least 1");
    info, err := vector_table_info(db, table);
    if err.kind return 0, err;
    if !info.dimensions return 0, vector_error(.RANGE, tprint("vector_recall: % is empty", table));
    if !queries.count || queries.count % info.dimensions != 0 {
        return 0, vector_error(.RANGE, tprint("vector_recall: % floats aren't a whole number of queries of %", queries.count, info.dimensions));
    }
    truth_sql: String_Builder;
    truth_sql.allocator = temp;
    print_to_builder(*truth_sql, "SELECT rowid, %(?1, %) AS distance FROM %", distance_function(info.metric), quoted(info.vector_column), quoted(table));
    if options.filter print_to_builder(*truth_sql, " WHERE (%)", options.filter);
    print_to_builder(*truth_sql, " ORDER BY distance, rowid LIMIT %", options.k);
    truth_text := builder_to_string(*truth_sql,, temp);
    search_sql := nearest_sql(table, info, options);

    found, wanted: int;
    for q: 0..queries.count / info.dimensions - 1 {
        query: [] float32;
        query.data = queries.data + q * info.dimensions;
        query.count = info.dimensions;
        args: [..] Any;
        args.allocator = temp;
        array_add(*args, query);
        array_add(*args, ..filter_arguments);
        truth, truth_err := query_all(db, Sqlite_Neighbor, truth_text, ..args,, temp);
        if truth_err.kind return 0, hint(truth_err);
        got, got_err := query_all(db, Sqlite_Neighbor, search_sql, ..args,, temp);
        if got_err.kind return 0, hint(got_err);
        for t: truth {
            for g: got if g.rowid == t.rowid { found += 1; break; }
        }
        wanted += truth.count;
    }
    if !wanted return 1, .{};
    return cast(float64) found / cast(float64) wanted, .{};
}

#scope_module

// What vec1 says about a table's model, as JSON, taken apart.
MODEL_SQL :: #string SQL
SELECT json_extract(model, '$.index') AS "index", json_extract(model, '$.distance') AS distance,
       coalesce(json_extract(model, '$.nbucket'), 0) AS buckets, coalesce(json_extract(model, '$.codesize'), 0) AS code_size,
       coalesce(json_extract(model, '$.quantizer'), 'none') AS quantizer
FROM vec1cat WHERE database = 'main' AND name = ? COLLATE NOCASE
SQL

#import "Basic";
#import "String";
#import "Math";
#import "sqlite";
C :: #import "sqlite/c";

// The SQL for [nearest]. Parameter 1 is the query; a filter's parameters follow it.
nearest_sql :: (table: string, info: Sqlite_Vector_Table, options: Sqlite_Nearest_Options) -> string {
    if info.index == .NONE && options.filter {
        // vec1 ignores `streaming` on this index, so a filter it can't check inside the search would leave fewer than k
        // rows. This index is a full scan anyway: do it here, exactly.
        return tprint("SELECT rowid, %1(?1, %2) AS distance FROM %3 WHERE (%4) ORDER BY distance, rowid LIMIT %5",
                      distance_function(info.metric), quoted(info.vector_column), quoted(table), options.filter, options.k);
    }
    reranking := info.approximate && options.rerank;
    fetch := options.k;
    if reranking fetch = max(ifx options.candidates > 0 then options.candidates else 10 * options.k, options.k);

    parameters: String_Builder;
    parameters.allocator = temp;
    print_to_builder(*parameters, "{K:%", fetch);
    if options.nprobe > 0 print_to_builder(*parameters, ", nprobe:%", formatFloat(options.nprobe, trailing_width = 6, zero_removal = .YES));
    // Streaming keeps the search going until enough rows pass a filter that vec1 can't check inside the search.
    if options.filter append(*parameters, ", streaming:1");
    append(*parameters, "}");

    inner: String_Builder;
    inner.allocator = temp;
    columns := ifx reranking then tprint("rowid, % AS v", quoted(info.vector_column)) else "rowid, distance";
    print_to_builder(*inner, "SELECT % FROM %(?1, '%')", columns, quoted(table), builder_to_string(*parameters,, temp));
    if options.filter print_to_builder(*inner, " WHERE (%)", options.filter);
    print_to_builder(*inner, " LIMIT %", fetch);

    // The outer ORDER BY puts streamed rows, which can come slightly out of order, back in order. ?1 comes first in
    // the text, so a filter's bare `?`s number from 2.
    if reranking {
        return tprint("SELECT rowid, %(?1, v) AS distance FROM (%) ORDER BY distance, rowid LIMIT %", distance_function(info.metric), builder_to_string(*inner,, temp), options.k);
    }
    return tprint("SELECT rowid, distance FROM (%) ORDER BY distance, rowid", builder_to_string(*inner,, temp));
}

// The names of a table's visible columns, in order, in temporary storage; for a vec1 table the vector comes first.
column_names :: (db: Sqlite_Db, table: string) -> [] string, Sqlite_Error {
    Name :: struct { name: string; }
    rows, err := query_all(db, Name, "SELECT name FROM pragma_table_info(?) ORDER BY cid", table,, temp);
    names: [..] string;
    names.allocator = temp;
    if err.kind return names, err;
    if !rows.count return names, vector_error(.ERROR, tprint("no such table: %", table));
    for rows array_add(*names, it.name);
    return names, .{};
}

metadata_name_problem :: (name: string) -> string {
    if !name return "has no name";
    for c: cast([] u8) name {
        ok := (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || c == #char "_" || (it_index > 0 && c >= #char "0" && c <= #char "9");
        if !ok return "may only hold letters, digits and underscores, and can't start with a digit";
    }
    lower := to_lower_copy(name,, temp);
    for string.["rowid", "distance", "cmd", "arg", "vector"] if lower == it return "is a name vec1 uses itself";
    return "";
}

metric_word :: (metric: Sqlite_Vector_Metric) -> string {
    return ifx metric == .COSINE then "cos" else "l2";
}

distance_function :: (metric: Sqlite_Vector_Metric) -> string {
    return ifx metric == .COSINE then "vec1_cos_distance" else "vec1_l2_distance";
}

quantizer_word :: (quantizer: Sqlite_Vector_Quantizer) -> string {
    if quantizer == {
        case .PQ;  return "pq";
        case .OPQ; return "opq";
        case .BQ;  return "bq";
    }
    return "none";
}

// "name", with any " inside doubled, in temporary storage.
quoted :: (name: string) -> string {
    return tprint("\"%\"", replace(name, "\"", "\"\"",, temp));
}

vector_error :: (kind: Sqlite_Error_Kind, message: string) -> Sqlite_Error {
    e: Sqlite_Error;
    e.kind = kind;
    e.code = cast(s32) kind;
    e.message = message;
    return e;
}

closed :: () -> Sqlite_Error {
    return vector_error(.MISUSE, "the connection is closed");
}

// Adds what to do to SQLite's message when vec1 isn't enabled on the connection.
hint :: (err: Sqlite_Error) -> Sqlite_Error {
    if !err.kind return err;
    out := err;
    if contains(err.message, "no such module: vec1") || contains(err.message, "no such function: vec1_") {
        out.message = tprint("%. Call enable_sqlite_vectors() before opening the connection, or enable_vectors(db) after", err.message);
    }
    return out;
}
