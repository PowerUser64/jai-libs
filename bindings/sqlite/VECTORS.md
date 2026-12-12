# Vector search

Nearest neighbours over float32 vectors, such as embeddings, by itself with `sqlite/vector`, or as a member of an ORM model. For everything else, see [README.md](README.md).

## With `sqlite/vector`

`sqlite/vector` adds [vec1](https://sqlite.org/vec1.html), the SQLite project's own vector-search extension, compiled into the same archive. A program that doesn't call `enable_sqlite_vectors` or `enable_vectors` links none of it.

**Status: vec1 is version 0.8.** Its file format and SQL may change before 1.0, and its authors list testing as work still to do; memory-safety problems are still being fixed, so this has a newer copy than the one in 3.54.1. So keep the vectors you store reproducible, expect to re-embed after an upgrade, and treat a database file holding vec1 tables as trusted input.

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/vector";

main :: () {
    enable_sqlite_vectors();                 // Once, before opening connections.
    db := open_sqlite(":memory:");
    defer close(*db);

    create_vector_table(db, "docs_vec", .COSINE, .FLAT, "year");    // A vector column, and a metadata column.
    insert_vector(db, "docs_vec", 1, float32.[0.9, 0.1, 0], 2021);
    insert_vector(db, "docs_vec", 2, float32.[0.1, 0.9, 0], 2024);
    insert_vector(db, "docs_vec", 3, float32.[0.8, 0.3, 0.1], 2024);

    hits, err := nearest(db, "docs_vec", float32.[1, 0, 0], .{k = 2, filter = "year >= ?"}, 2022);
    defer array_free(hits);
    if err.kind { print("%\n", error_text(err)); exit(1); }
    for hits print("row % at distance %\n", it.rowid, it.distance);    // row 3, then row 2
}
```

A vector is an array of float32, stored as a BLOB of its bytes in this machine's byte order. `sqlite` binds `[] float32`, `[N] float32` and `[..] float32` that way everywhere (`bind`, `exec`, the `query_*` procedures, `bind_struct`), `column_vector(row, i, out)` copies one back, and `row_as` fills a `[N] float32` member, failing on a blob of the wrong length rather than leaving zeros.

| `sqlite/vector` | |
|---|---|
| `enable_sqlite_vectors() -> err` | vec1 on every connection opened afterwards, process-wide. Safe twice |
| `enable_vectors(db) -> err` | vec1 on one connection that's already open |
| `vector_info(db) -> string, err` | `"version 0.8 (AVX2, multi-threaded)"`: the code vec1 chose for this processor |
| `create_vector_table(db, name, metric = .COSINE, index = .FLAT, metadata..) -> err` | `.L2` or `.COSINE`; `.FLAT` or `.NONE` |
| `insert_vector(db, table, rowid, vector, metadata..) -> err` | For many rows, prepare the INSERT yourself and `bind` each vector, or `bind_static` |
| `nearest(db, table, query, options, filter_arguments..) -> [] Sqlite_Neighbor, err` | `.rowid` and `.distance`, nearest first, in `context.allocator`. Options: `k`, `filter`, `rerank`, `candidates`, `nprobe` |
| `vector_table_info(db, table) -> Sqlite_Vector_Table, err` | Metric, index, whether it's approximate, dimensions |
| `train_vector_index(db, table, options) -> err` | An approximate index: `buckets`, `quantizer` (`.OPQ`, `.PQ`, `.BQ`, `.NONE`), `code_size`, `sample`, `threads` |
| `vector_recall(db, table, queries, options, filter_arguments..) -> float64, err` | How much of the true k nearest `nearest` finds with those options |

In SQL, the same table answers `SELECT rowid, distance FROM docs_vec(:query, 10)`, and `vec1_l2_distance(a, b)`, `vec1_cos_distance(a, b)`, `vec1_info()`, `vec1_train` and `vec1_config` are there; see vec1's [reference](https://sqlite.org/vec1ref.html). L2 distances are squared. Cosine distance is 1 minus the cosine similarity, from 0 to 2.

## How big, and which index

Measured with 384 dimensions on one AMD Ryzen AI MAX+ 395 core, with AVX2 ([research notes](https://github.com/PowerUser64/jai-libs/blob/trunk/docs/research/sqlite-vector.md)):

| Vectors | Use | Expect |
|---|---|---|
| Under about 5,000 | `.FLAT` or `.NONE` | Effectively instant |
| Up to about 100,000 | `.FLAT`, the default | Under about 30 ms a query exactly, about 50 ms without AVX2. **Most uses stop here** |
| 100,000 to about 2 million | `train_vector_index` with OPQ, `code_size` 64, and reranking (the default); measure recall against the exact answer | 1 to 7 ms a query on the data tried. Nobody has published vec1 numbers beyond 1.3 million |
| Beyond that | Untested here; consider a dedicated vector store | |

Time grows with dimensions times rows, so divide the row counts by 4 for 1,536 dimensions.

**Approximate search needs measured recall.** A trained index finds candidates from compressed codes, and how many true neighbours it misses depends heavily on the data: recall@10 measured from **0.31 to 0.98** across real embeddings and synthetic data, with reranking, at the settings tried. `nearest` reranks by default: on a trained table with compressed codes it asks the index for `candidates` rows (10 * k by default) and keeps the k nearest by true distance, so the distances it returns are exact even when the set isn't. Run `vector_recall` on queries like your real ones, not rows of the table itself, and raise `nprobe`, `candidates` or `code_size` until it's enough. vec1 needs at least 128 training vectors a bucket.

**Filters.** `filter` is SQL on the table's metadata columns. vec1 applies a comparison on a metadata column (`=`, `<`, `IS NULL` and so on) inside the search. Anything else, even a bare `in_stock`, is applied afterwards; `nearest` then has vec1 keep proposing rows until k pass, so the count stays right. vec1 can't do that on an index of `.NONE`, so there a filtered `nearest` compares every row directly, which is what that index does anyway. `nearest_models` does the same with `where` on the model's columns, and hands vec1 the comparisons on columns noted `@vector_filter`, which are its metadata columns: see [Filters during the search](#filters-during-the-search).

## Limits

- **float32 only**: no int8, float16 or bit vectors.
- **L2 and cosine only**: no dot product. For normalized vectors, cosine gives the same order.
- **No partition keys.** Metadata columns, up to 255, are the way to filter inside the search.
- 2 to 4,096 dimensions, and every vector in a table has the length of the first.
- Vectors are stored in machine byte order. All five targets here are little-endian.
- `vec1_train` with several threads uses native threads. Its `progress` callback hasn't been tried with a Jai procedure.

## Vector members

A `[N] float32` with `@vector(N,cos)` or `@vector(N,l2)` isn't a column of the model's table. It lives in a vec1 table of its own, `<table>_<member>`, keyed by the row's integer key, and the ORM keeps the two in step:

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/orm";
#import "sqlite/vector";

Doc :: struct @table(docs) {
    id:        s64;           @primary_key
    title:     string;
    year:      int;
    embedding: [384] float32; @vector(384,cos)
}

main :: () {
    enable_sqlite_vectors();                  // Before opening: vec1 must be on the connection.
    db := open_database("docs.db");
    defer close(*db);
    create_table(db, Doc);                    // docs, docs_embedding, and two triggers.

    doc: Doc;
    doc.title = "cats";
    doc.year = 2024;
    for * doc.embedding it.* = 0.01;          // Your model's output, in practice.
    insert_id(db, doc);

    query: [384] float32;
    for * query it.* = 0.02;
    since := 2020;
    hits, err := nearest_models(db, Doc, .embedding, query, k = 5, where = (#code it.year >= since));
    defer free_rows(hits);
    for hits print("% %\n", it.row.title, it.distance);
}
```

| Operation | What happens to the vector |
|---|---|
| `create_table`, `create_tables` | Creates `<table>_<member>` with the note's metric and a flat index (or `none`), only if it isn't there, so a trained index is never replaced. Adds a trigger deleting the vector with its row, and one moving it when the key changes |
| `insert`, `insert_id`, `insert_many` | Writes it in the same transaction as the row, under the row's key. A vector vec1 refuses, such as one holding NaN, undoes the row too, with a message naming the member |
| `update` | Replaces it. Through an `Orm_Partial` that holds the vector, too |
| `update_where`, `update_all` | `#code it.embedding = v` gives every matching row the vector `v`, a `[N] float32` or a slice of N, alongside any columns set in the same `#code`. Which rows match is decided before anything changes. The count is of matching rows. A wrong length or a NaN changes nothing. A filter can't compare a vector, and `upsert`'s `set` can't assign one |
| `upsert` | Replaces it by default. With your own `set`, a row that was already there keeps its vector, and a new row gets the one given |
| `delete`, `delete_by_id`, `delete_where`, `delete_all`, a cascade | The trigger deletes it. Rollback restores both |
| `find`, `select`, `find_where`, `each`, `load_many`, `load_one`, `select_dynamic` | Read it back, exactly. A row written without the ORM has no vector, and reading it is an error saying so |
| `fetch` | Needs a result column named as its column would be (`embedding`, or `meta_embedding` through `@flatten`), as for any other: `select d.*, v.vector as embedding from docs d join docs_embedding v on v.rowid = d.id`. `select * from docs` is an error, never a zero vector |
| `nearest_models(db, T, .member, query, k = 10, where = ALL_ROWS, candidates = 0, nprobe = 0)` | The k nearest rows that match `where`, as `[] Orm_Neighbor(T)` with `.row` and `.distance`. Distances are always recomputed from the stored vectors. `.member` may also be written `#code it.member`; a member inside a `@flatten` struct is named by its path, `#code it.meta.embedding`. `T` may be an `Orm_Partial` that holds the vector, with or without the key |
| `nearest_models_sql(T, .member, where)` | The SQL `nearest_models` runs, as a constant, to read or to `EXPLAIN QUERY PLAN` |
| `vector_table_name(T, .member)` | `"docs_embedding"`, for `train_vector_index`, `vector_recall` and your own SQL |
| `plan_schema`, `check_schema` | Plan a missing vector table as a `CREATE_TABLE` step. vec1's own tables are left alone: the planner compares only the model's table and the vector table's columns, and never rebuilds a virtual table, so a vector table whose `@vector_filter` columns differ is a `BLOCKED` step (see below). A rebuild of the model's table keeps the vectors and recreates the triggers |
| `check_model`, any ORM call | Reject a length that disagrees with the array, an element that isn't float32, a model without a one-column integer `@primary_key`, an unknown metric, `@vector` together with another storage note, two vector members that would share a table, and a misused `@vector_filter` |

The compile-time SQL checks (`fetch_checked`, `check_sql`, `check_migrations`) know vec1, so SQL using `docs_embedding` is checked like any other, and `check_migrations` reports a vector table the migrations never create, one whose columns differ from the model's `@vector_filter` columns, and, for a model with them, a missing `<table>_<member>_key` trigger. If the compile-time SQLite has no vec1, such as one built before it was added, SQL for models with `@vector` members is skipped with a warning on your line instead of failing; rebuild it with `tools/make_shared.jai`, or delete `.build`.

To make search approximate, train the vector table like any other: `train_vector_index(db, vector_table_name(Doc, .embedding))`. `nearest_models` then asks the index for `candidates` rows (10 * k by default) and keeps the k nearest by true distance. Measure what that costs with `vector_recall`, as under [How big, and which index](#how-big-and-which-index).

### Filters during the search

By default `where` is applied after vec1 proposes a row: `nearest_models` joins each proposal to the model's table, checks `where`, and has vec1 keep proposing until k rows pass. That's exact on a flat index, but a filter that few rows pass makes vec1 propose, and the ORM join, many rows that are thrown away.

`@vector_filter` on a column puts a copy of it in each of the model's vector tables, as a vec1 metadata column, and `nearest_models` reads that copy in `where`, so vec1 compares it while it searches and only counts rows that pass:

```jai,ignore
Item :: struct @table(items) {
    id:        s64;           @primary_key
    category:  int;           @vector_filter
    lang:      string;        @vector_filter
    name:      string;
    embedding: [384] float32; @vector(384,cos)
}

hits := nearest_models(db, Item, .embedding, query, k = 10, where = (#code it.category == c && it.lang == "en" && it.name != skip));
```

What vec1 can do itself, and so what the ORM can hand it, is a comparison of one `@vector_filter` column with a value: `==`, `<`, `<=`, `>`, `>=`, `== null`, `!= null`, `is_same`, and `in(it.x, list)`, joined with `&&`. Here vec1 checks `category` and `lang`. Everything else is still applied afterwards, exactly as without the note: `!=` (vec1 has no not-equal), `||` between different columns, arithmetic such as `it.price + 1 > 2`, `like`, and any column without the note, such as `name` above. The answer is the same either way; only the work differs. To see which parts vec1 takes, run `EXPLAIN QUERY PLAN` on `nearest_models_sql(Item, .embedding, where)`: the vector table's line ends in `INDEX 5:P` followed by a letter per comparison vec1 makes (A is `=`, B `<`, C `>`, D `<=`, E `>=`, F `IS`, G `IS NULL`, H `IS NOT NULL`, I `IN`) and the metadata column's number in hex.

Measured on one AMD Ryzen AI MAX+ 395 core with AVX2, an optimized build (`-o`) and an in-memory database, averaging 20 queries for k = 10, one run each, so read them as a rough guide:

| Vectors | Rows passing the filter | `where` afterwards | With `@vector_filter` |
|---|---|---|---|
| 50,000 × 384, flat | 1% | 27 ms a query | 12 ms |
| 50,000 × 384, flat | 10% | 14 ms | 12 ms |
| 20,000 × 384, trained (PQ, 48 bytes), clustered synthetic data | 1% | 7.0 ms, recall@10 1.0 | 1.1 ms, recall@10 1.0 |
| 20,000 × 384, trained, the same | 10% | 1.5 ms | 0.9 ms |

The copies are kept in step by the database itself: inserts copy them from the row just written (defaults included), and a trigger, `<table>_<member>_key`, copies them whenever the row's key or one of them changes, whoever runs the UPDATE, so raw SQL, `update_where`, `upsert`, cascades and rollbacks all keep them right. vec1 compares the copies with SQLite's rules, without the column's type affinity, so a value compares as it is stored; the ORM's type checks already keep text from being compared with a number.

The note takes an integer, float, bool, string, enum (`@as_text` too), `Orm_Id` or `Orm_Nullable` of those; not the key, which is the vector table's rowid already; and a column whose name vec1 can use (letters, digits and `_`, and not `vector`, `distance`, `rowid`, `cmd` or `arg`: rename it with `@column`). vec1 allows 255 of them.

**Adding or removing a `@vector_filter` on a table that exists** changes the vector table's columns, and a vec1 table can't gain or lose columns. `plan_schema` and `check_schema` report it as a `BLOCKED` step rather than rebuilding the table, as with any virtual table. Remake it in a migration of your own, which keeps the vectors but not a trained index (train again afterwards), then run `create_table` or apply a plan to make the new trigger:

```sql
CREATE VIRTUAL TABLE items_embedding_new USING vec1(vector, category, lang);
INSERT INTO items_embedding_new(cmd, arg) VALUES ('rebuild', '{index:"flat", distance:"cos"}');
INSERT INTO items_embedding_new(rowid, vector, category, lang)
    SELECT v.rowid, v.vector, i.category, i.lang FROM items_embedding v JOIN items i ON i.id = v.rowid;
DROP TRIGGER items_embedding_delete;
DROP TRIGGER items_embedding_key;
DROP TABLE items_embedding;
ALTER TABLE items_embedding_new RENAME TO items_embedding;
```

The triggers go first because SQLite refuses to rename a table while a trigger names one that's missing. A test runs this recipe.

### Vectors in nested structs and partial rows

A `@vector` member can sit inside a struct the model holds through `using` or `@flatten`, named as a column would be: `using stamp: Stamp` holding `shade` gives `docs_shade`, found with `.shade` or `#code it.stamp.shade`; `meta: Meta; @flatten` holding `embedding` gives `docs_meta_embedding`, found with `#code it.meta.embedding`. Two vector members that would get the same table are a compile error.

An `Orm_Partial` that names a vector member reads it, writes it with `update` (which needs the key, as always) and `update_where`, and searches it with `nearest_models`. Without the key it still finds its vectors, by the model's key.
