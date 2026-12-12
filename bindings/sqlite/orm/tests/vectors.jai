// @vector members: stored in a vec1 table beside the model's, kept in step, read back, and searched. What's stored is
// checked with raw SQL; distances against float64 computed here.

#import "Math";
#import "sqlite/vector";

Vec_Doc :: struct @table(vec_docs) {
    id:        s64;          @primary_key
    title:     string;
    year:      int;
    embedding: [8] float32;  @vector(8,cos)
}

Vec_Point :: struct @table(vec_points) {
    id:       s64;           @primary_key
    label:    string;        @unique
    position: [3] float32;   @vector(3,l2)
    colour:   [4] float32;   @vector(4,l2,none)
}

VEC_SCHEMA :: Type.[Vec_Doc, Vec_Point];

vec_db :: () -> Sqlite_Db {
    err := enable_sqlite_vectors();
    assert(err.kind == .NONE, "%", error_text(err));
    db := memory_db();
    err = create_tables(db, VEC_SCHEMA);
    assert(err.kind == .NONE, "%", error_text(err));
    return db;
}

// A fixed sequence of floats in [-1, 1), so failures reproduce.
Floats :: struct { state: u64; }
next_float :: (f: *Floats) -> float32 #no_aoc {
    f.state = f.state * 6364136223846793005 + 1442695040888963407;
    return cast(float32) (cast(float64) (f.state >> 40) / cast(float64) (1 << 24)) * 2 - 1;
}
fill_vector :: (f: *Floats, v: [] float32) { for * v it.* = next_float(f); }

cos_distance :: (a: [] float32, b: [] float32) -> float64 {
    dot, na, nb: float64;
    for a {
        x, y := cast(float64) it, cast(float64) b[it_index];
        dot += x * y;
        na += x * x;
        nb += y * y;
    }
    return 1 - dot / sqrt(na * nb);
}

l2_distance :: (a: [] float32, b: [] float32) -> float64 {
    s: float64;
    for a {
        d := cast(float64) it - cast(float64) b[it_index];
        s += d * d;
    }
    return s;
}

stored_vector :: (db: Sqlite_Db, table: string, rowid: s64) -> [] float32, found: bool {
    q := prepare(db, tprint("select vector from % where rowid = ?", table));
    defer close(*q);
    bind(q, 1, rowid);
    out := NewArray(16, float32,, temp);
    found := false;
    for row: rows(*q) {
        bytes := column(row, 0, [] u8);
        out.count = bytes.count / 4;
        found = column_vector(row, 0, out).kind == .NONE;
    }
    return out, found;
}

same_floats :: (a: [] float32, b: [] float32) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}

doc :: (f: *Floats, title: string, year: int) -> Vec_Doc {
    d: Vec_Doc;
    d.title = title;
    d.year = year;
    fill_vector(f, d.embedding);
    return d;
}

Kept_Vector :: struct @table(kept_vectors) { id: s64; @primary_key meta: struct { shade: [3] float32; @vector(3,cos)
}; @flatten }
KEPT_VECTOR_SQL :: #run -> string {
    mark := get_temporary_storage_mark();
    schema_sql(Type.[Kept_Vector],, temp);
    set_temporary_storage_mark(mark);
    for 1..500 tprint("%", "################################################################");
    return schema_sql(Type.[Kept_Vector]);
};

what_is_kept_of_vectors_outlives_the_callers_allocator :: (t: *Test) {
    expect(contains(KEPT_VECTOR_SQL, "\"kept_vectors_meta_shade\""), KEPT_VECTOR_SQL);
    expect(!contains(KEPT_VECTOR_SQL, "##"), KEPT_VECTOR_SQL);
    expect_equal(KEPT_VECTOR_SQL, schema_sql(Type.[Kept_Vector],, temp));
} @test

vector_tables_are_made_with_their_triggers :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where type = 'table' and name = 'vec_docs_embedding' and sql like '%USING vec1(vector)%'"), 1);
    for string.["vec_docs_embedding_delete", "vec_docs_embedding_key", "vec_points_position_delete", "vec_points_colour_key"] {
        expect_equal(raw_int(db, "select count(*) from sqlite_schema where type = 'trigger' and name = ?", it), 1, it);
    }
    info, err := vector_table_info(db, "vec_docs_embedding");
    expect(err.kind == .NONE && info.metric == .COSINE && info.index == .FLAT, tprint("% %", info, err.message));
    colour := vector_table_info(db, "vec_points_colour");
    expect(colour.metric == .L2 && colour.index == .NONE, tprint("%", colour));
    expect_equal(vector_table_name(Vec_Doc, .embedding), "vec_docs_embedding");
    expect_equal(vector_table_name(Vec_Point, #code it.colour), "vec_points_colour");

    // Creating again changes nothing, and never replaces a trained index.
    f := Floats.{1};
    for 1..600 insert_id(db, doc(*f, "d", 2000));    // vec1 trains on at least 128 vectors a bucket.
    expect_equal(train_vector_index(db, "vec_docs_embedding", .{buckets = 4, quantizer = .PQ}).kind, Sqlite_Error_Kind.NONE);
    expect_equal(create_tables(db, VEC_SCHEMA).kind, Sqlite_Error_Kind.NONE);
    expect_equal(create_table(db, Vec_Doc).kind, Sqlite_Error_Kind.NONE);
    trained := vector_table_info(db, "vec_docs_embedding");
    expect(trained.index == .TRAINED && trained.metric == .COSINE, tprint("%", trained));
} @test

vectors_round_trip_through_every_read_and_write :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{42};

    first := doc(*f, "first", 2020);
    stored, err := insert(db, first);
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(stored.id == 1 && same_floats(stored.embedding, first.embedding), "insert returns the vector");
    raw, found := stored_vector(db, "vec_docs_embedding", 1);
    expect(found && same_floats(raw, first.embedding), "the vector is in vec_docs_embedding under the row's key");

    second := doc(*f, "second", 2021);
    id, id_err := insert_id(db, second);
    expect_equal(id_err.kind, Sqlite_Error_Kind.NONE);
    many: [3] Vec_Doc;
    for * many it.* = doc(*f, tprint("many %", it_index), 2022);
    expect_equal(insert_many(db, many).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 5);
    for many {
        back, has := stored_vector(db, "vec_docs_embedding", 3 + it_index);
        expect(has && same_floats(back, it.embedding), tprint("insert_many row %", it_index));
    }

    got, was_found, find_err := find(db, Vec_Doc, id.value);
    defer free_row(*got);
    expect(find_err.kind == .NONE && was_found && got.title == "second" && same_floats(got.embedding, second.embedding), "find");

    all, select_err := select(db, Vec_Doc, order_by = #code it.id);
    defer free_rows(all);
    expect(select_err.kind == .NONE && all.count == 5, error_text(select_err));
    for all if it_index >= 2 expect(same_floats(it.embedding, many[it_index - 2].embedding), "select");

    each_err: Sqlite_Error;
    seen := 0;
    for row: each(db, Vec_Doc, #code it.year == 2022, error = *each_err) {
        expect(same_floats(row.embedding, many[seen].embedding), "each");
        seen += 1;
    }
    expect(each_err.kind == .NONE && seen == 3, error_text(each_err));

    // update replaces the vector; upsert replaces it by default, and keeps it with a `set` of your own.
    changed := got;
    fill_vector(*f, changed.embedding);
    expect_equal(update(db, changed).kind, Sqlite_Error_Kind.NONE);
    back, has := stored_vector(db, "vec_docs_embedding", id.value);
    expect(has && same_floats(back, changed.embedding), "update writes the vector");

    replacement := changed;
    replacement.title = "second, again";
    fill_vector(*f, replacement.embedding);
    up, up_err := upsert(db, replacement, #code it.id);
    defer free_row(*up);
    expect(up_err.kind == .NONE && up.title == "second, again" && same_floats(up.embedding, replacement.embedding), error_text(up_err));
    back, has = stored_vector(db, "vec_docs_embedding", id.value);
    expect(has && same_floats(back, replacement.embedding), "upsert replaces the vector");

    ignored := replacement;
    fill_vector(*f, ignored.embedding);
    kept, kept_err := upsert(db, ignored, #code it.id, set = #code it.year += 1);
    defer free_row(*kept);
    expect(kept_err.kind == .NONE && kept.year == 2022 && same_floats(kept.embedding, replacement.embedding), "upsert with set keeps the vector");

    fresh := doc(*f, "fresh", 2030);
    fresh.id = 77;
    made, made_err := upsert(db, fresh, #code it.id, set = #code it.year += 1);
    defer free_row(*made);
    expect(made_err.kind == .NONE && made.year == 2030 && same_floats(made.embedding, fresh.embedding), "upsert with set on a new row writes its vector");
    back, has = stored_vector(db, "vec_docs_embedding", 77);
    expect(has && same_floats(back, fresh.embedding), "the new row's vector is stored");

    // fetch is strict: a vector member needs a column, so a plain SELECT * is an error, never a zero vector.
    plain, plain_err := fetch(db, Vec_Doc, "select * from vec_docs");
    expect(plain_err.kind == .MISMATCH && contains(plain_err.message, "embedding") && plain.count == 0, error_text(plain_err));
    joined, joined_err := fetch(db, Vec_Doc, "select d.*, v.vector as embedding from vec_docs d join vec_docs_embedding v on v.rowid = d.id where d.id = ?", 1);
    defer free_rows(joined);
    expect(joined_err.kind == .NONE && joined.count == 1 && same_floats(joined[0].embedding, first.embedding), error_text(joined_err));
} @test

deletes_and_rollbacks_cover_both_tables :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{7};
    a := insert_id(db, doc(*f, "a", 2020));
    b := insert_id(db, doc(*f, "b", 2021));
    c := insert_id(db, doc(*f, "c", 2022));
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 3);

    expect_equal(delete_by_id(db, Vec_Doc, a.value).kind, Sqlite_Error_Kind.NONE);
    _, has := stored_vector(db, "vec_docs_embedding", a.value);
    expect(!has, "the trigger deletes the vector with its row");

    tx, err := begin(db);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    n := delete_where(db, Vec_Doc, #code it.year >= 2021);
    expect_equal(n, 2);
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 0);
    extra := insert_id(db, doc(*f, "extra", 2023));
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 1);
    expect_equal(rollback(*tx).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_docs"), 2);
    expect_equal(raw_text(db, "select group_concat(rowid) from (select rowid from vec_docs_embedding order by rowid)"), tprint("%,%", b.value, c.value));
    _, has = stored_vector(db, "vec_docs_embedding", extra.value);
    expect(!has, "the rolled-back insert's vector is gone");

    // Changing a key moves the vector with it.
    moved, move_err := update_where(db, Vec_Doc, #code it.id = 500, #code it.id == b.value);
    expect(move_err.kind == .NONE && moved == 1, error_text(move_err));
    _, has = stored_vector(db, "vec_docs_embedding", b.value);
    expect(!has, "nothing left under the old key");
    row, found := find(db, Vec_Doc, 500);
    defer free_row(*row);
    expect(found && row.title == "b", "found under the new key, vector and all");
} @test

failed_vector_writes_undo_the_row :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{3};
    zero: float32 = 0;
    bad := doc(*f, "bad", 2020);
    bad.embedding[5] = zero / zero;

    _, err := insert(db, bad);
    expect(err.kind != .NONE && contains(err.message, "vec_docs.embedding") && contains(err.message, "non-finite"), error_text(err));
    _, id_err := insert_id(db, bad);
    expect(id_err.kind != .NONE, "insert_id of a NaN");
    batch := Vec_Doc.[doc(*f, "fine", 2020), bad];
    expect(insert_many(db, batch).kind != .NONE, "insert_many with a NaN");
    expect_equal(raw_int(db, "select count(*) from vec_docs"), 0);
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 0);

    // Inside a transaction of yours, a failed write undoes only itself.
    tx := begin(db);
    good := insert_id(db, doc(*f, "good", 2020));
    _, bad_err := insert_id(db, bad);
    expect(bad_err.kind != .NONE, "insert_id of a NaN inside a transaction");
    good_row, found := find(db, Vec_Doc, good.value);
    defer free_row(*good_row);
    expect(found, "the earlier write is still there");
    changed := good_row;
    changed.embedding[0] = zero / zero;
    changed.title = "changed";
    expect(update(db, changed).kind != .NONE, "update with a NaN");
    expect_equal(raw_text(db, "select title from vec_docs where id = ?", good.value), "good");
    expect_equal(commit(*tx).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_docs"), 1);
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 1);

    // A row written without the ORM has no vector, and reading it says so.
    exec(db, "insert into vec_docs(id, title, year) values (90, 'raw', 2000)");
    _, raw_found, raw_err := find(db, Vec_Doc, 90);
    expect(raw_err.kind == .MISMATCH && contains(raw_err.message, "has no vector"), error_text(raw_err));
} @test

nearest_models_matches_brute_force :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{1234};
    docs: [200] Vec_Doc;
    for * docs {
        it.* = doc(*f, "d", 2015 + it_index % 10);
        it.id = insert_id(db, it.*).value;
    }
    points: [100] Vec_Point;
    for * points {
        it.label = tprint("p%", it_index);
        fill_vector(*f, it.position);
        fill_vector(*f, it.colour);
        it.id = insert_id(db, it.*).value;
    }

    Best :: struct { id: s64; distance: float64; }
    for q: 0..9 {
        query: [8] float32;
        fill_vector(*f, query);
        for filtered: bool.[false, true] {
            truth: [..] Best;
            truth.allocator = temp;
            for docs {
                if filtered && it.year < 2022 continue;
                array_add(*truth, .{it.id, cos_distance(it.embedding, query)});
            }
            for i: 1..truth.count - 1 {    // Insertion sort, nearest first.
                j := i;
                while j > 0 && truth[j - 1].distance > truth[j].distance {
                    swap := truth[j];
                    truth[j] = truth[j - 1];
                    truth[j - 1] = swap;
                    j -= 1;
                }
            }
            since := 2022;
            hits: [] Orm_Neighbor(Vec_Doc);
            err: Sqlite_Error;
            if filtered hits, err = nearest_models(db, Vec_Doc, .embedding, query, k = 5, where = (#code it.year >= since),, temp);
            else        hits, err = nearest_models(db, Vec_Doc, .embedding, query, k = 5,, temp);
            expect_equal(err.kind, Sqlite_Error_Kind.NONE, error_text(err));
            expect_equal(hits.count, 5);
            for hits {
                expect(it.row.id == truth[it_index].id, tprint("query % filtered %: rank % is %, wanted %", q, filtered, it_index, it.row.id, truth[it_index].id));
                expect(abs(it.distance - truth[it_index].distance) < 1.0e-5, tprint("distance % vs %", it.distance, truth[it_index].distance));
                expect(same_floats(it.row.embedding, docs[it.row.id - 1].embedding) && it.row.year == docs[it.row.id - 1].year, "the row comes back whole");
                if filtered expect(it.row.year >= 2022, "filter");
            }
        }
    }

    // L2, on a second member of another model, and k beyond what matches.
    query := float32.[0.1, -0.2, 0.3];
    hits, err := nearest_models(db, Vec_Point, #code it.position, query, k = 3);
    defer free_rows(hits);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    best: s64 = -1;
    best_distance: float64 = 1.0e9;
    for points if l2_distance(it.position, query) < best_distance { best_distance = l2_distance(it.position, query); best = it.id; }
    expect(hits.count == 3 && hits[0].row.id == best && abs(hits[0].distance - best_distance) < 1.0e-5, tprint("%", hits[0]));
    label := "p7";
    few := nearest_models(db, Vec_Point, .colour, float32.[0, 0, 0, 0], k = 10, where = (#code it.label == label),, temp);
    expect(few.count == 1 && few[0].row.label == "p7", tprint("% rows", few.count));
    _, k_err := nearest_models(db, Vec_Point, .colour, float32.[0, 0, 0, 0], k = 0,, temp);
    expect_equal(k_err.kind, Sqlite_Error_Kind.RANGE);
    _, length_err := nearest_models(db, Vec_Point, .colour, float32.[0, 0, 0],, temp);
    expect(length_err.kind != .NONE, "a query of the wrong length");
} @test

nearest_models_reranks_a_trained_index :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{99};
    docs: [3000] Vec_Doc;
    tx := begin(db);
    for * docs {
        it.* = doc(*f, "d", 2020);
        it.id = insert_id(db, it.*).value;
    }
    commit(*tx);
    // One byte per vector loses most of the order, so only reranking by true distance can get it back.
    err := train_vector_index(db, vector_table_name(Vec_Doc, .embedding), .{buckets = 16, quantizer = .PQ, code_size = 1});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, error_text(err));
    info := vector_table_info(db, "vec_docs_embedding");
    expect(info.approximate, tprint("%", info));

    found: [2] int;
    wanted: int;
    for q: 0..19 {
        query: [8] float32;
        fill_vector(*f, query);
        distances: [3000] float64;
        for docs distances[it_index] = cos_distance(it.embedding, query);
        // The control asks the index for only k rows, so their order comes from the codes alone.
        for candidates: int.[5, 200] {
            hits, hits_err := nearest_models(db, Vec_Doc, .embedding, query, k = 5, candidates = candidates, nprobe = 16,, temp);
            expect_equal(hits_err.kind, Sqlite_Error_Kind.NONE, error_text(hits_err));
            for hits {
                expect(abs(it.distance - distances[it.row.id - 1]) < 1.0e-5, "a true distance");
                if it_index expect(hits[it_index - 1].distance <= it.distance, "nearest first");
                // Is it among the true 5 nearest? Compared in float64 throughout, as vec1's float32 sums differ slightly.
                mine := distances[it.row.id - 1];
                closer := 0;
                for d: distances if d < mine closer += 1;
                if closer < 5 found[ifx candidates == 5 then 0 else 1] += 1;
            }
        }
        wanted += 5;
    }
    // A filter on a table with compressed codes: vec1 streams, and the default 10 * k candidates are reranked.
    for q: 0..4 {
        query: [8] float32;
        fill_vector(*f, query);
        title := "d";
        hits, hits_err := nearest_models(db, Vec_Doc, .embedding, query, k = 5, nprobe = 16, where = (#code it.title == title),, temp);
        expect(hits_err.kind == .NONE && hits.count == 5, tprint("a filtered search of a trained index: % rows, %", hits.count, error_text(hits_err)));
        for hits {
            expect(abs(it.distance - cos_distance(docs[it.row.id - 1].embedding, query)) < 1.0e-5, "a true distance, filtered");
            if it_index expect(hits[it_index - 1].distance <= it.distance, "nearest first, filtered");
        }
    }
    control := cast(float64) found[0] / cast(float64) wanted;
    recall := cast(float64) found[1] / cast(float64) wanted;
    expect(recall >= 0.95, tprint("recall % with 200 candidates from every bucket", recall));
    expect(recall > control + 0.2, tprint("reranking 200 candidates gave %, and 5 gave %", recall, control));
} @test

the_planner_leaves_vec1_alone :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{5};
    insert_id(db, doc(*f, "kept", 2024));
    plan, err := plan_schema(db, VEC_SCHEMA);
    defer free_plan(*plan);
    expect(err.kind == .NONE && plan.steps.count == 0, tprint("% %", err.message, plan.steps));
    expect_equal(check_schema(db, VEC_SCHEMA).kind, Sqlite_Error_Kind.NONE);

    // A missing vector table is planned, and applying the plan makes it.
    exec(db, "drop table vec_points_colour");
    plan2, err2 := plan_schema(db, VEC_SCHEMA);
    defer free_plan(*plan2);
    expect(err2.kind == .NONE && plan2.steps.count == 1 && plan2.steps[0].kind == .CREATE_TABLE, tprint("%", plan2.steps));
    expect(check_schema(db, VEC_SCHEMA).kind != .NONE, "check_schema notices");
    expect_equal(apply_plan(db, plan2, .ADDITIVE).kind, Sqlite_Error_Kind.NONE);
    expect_equal(check_schema(db, VEC_SCHEMA).kind, Sqlite_Error_Kind.NONE);

    // A fresh database gets the model's table and its vector tables.
    empty := memory_db();
    defer close(*empty);
    plan3, err3 := plan_schema(empty, VEC_SCHEMA);
    defer free_plan(*plan3);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE);
    expect_equal(apply_plan(empty, plan3, .ADDITIVE).kind, Sqlite_Error_Kind.NONE);
    expect_equal(check_schema(empty, VEC_SCHEMA).kind, Sqlite_Error_Kind.NONE);
    expect_equal(insert_id(empty, doc(*f, "after a plan", 2024)).value, 1);
    expect_equal(raw_int(empty, "select count(*) from vec_docs_embedding"), 1);
} @test

Vec_Doc_Wider :: struct @table(vec_docs) {
    id:        s64;          @primary_key
    title:     string;
    year:      float64;      // Was an int: a rebuild.
    embedding: [8] float32;  @vector(8,cos)
}

a_rebuild_keeps_vectors_and_triggers :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{11};
    original := doc(*f, "kept", 2024);
    id := insert_id(db, original);
    plan, err := plan_schema(db, Type.[Vec_Doc_Wider]);
    defer free_plan(*plan);
    expect(err.kind == .NONE && plan.steps.count == 1 && plan.steps[0].kind == .REBUILD, tprint("% %", err.message, plan.steps));
    expect_equal(apply_plan(db, plan, .ADDITIVE | .REBUILD).kind, Sqlite_Error_Kind.NONE);
    row, found := find(db, Vec_Doc_Wider, id.value);
    defer free_row(*row);
    expect(found && same_floats(row.embedding, original.embedding), "the vector survives the rebuild");
    expect_equal(delete(db, row).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), 0);    // The delete trigger came back.
} @test

zero_connections_fail_clearly_with_vectors :: (t: *Test) {
    db: Sqlite_Db;
    f := Floats.{1};
    expect_equal(create_table(db, Vec_Doc).kind, Sqlite_Error_Kind.MISUSE);
    _, err := insert(db, doc(*f, "x", 1));
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect_equal(update(db, doc(*f, "x", 1)).kind, Sqlite_Error_Kind.MISUSE);
    hits, near_err := nearest_models(db, Vec_Doc, .embedding, float32.[1, 0, 0, 0, 0, 0, 0, 0]);
    expect(near_err.kind == .MISUSE && hits.count == 0, error_text(near_err));
    orm: Orm_Database;
    close(*orm);
    close(*orm);
    _, orm_err := nearest_models(orm, Vec_Doc, .embedding, float32.[1, 0, 0, 0, 0, 0, 0, 0]);
    expect_equal(orm_err.kind, Sqlite_Error_Kind.MISUSE);
} @test

// SQL over vector tables is checked while compiling, against a compile-time SQLite that has vec1.
Near_Row :: struct { id: s64; title: string; dist: float64; }
VEC_MIGRATIONS :: Orm_Migration.[
    .{1, "0001_docs.sql", #string SQL
CREATE TABLE vec_docs (id INTEGER PRIMARY KEY, title TEXT NOT NULL, year INTEGER NOT NULL) STRICT;
CREATE VIRTUAL TABLE vec_docs_embedding USING vec1(vector);
INSERT INTO vec_docs_embedding(cmd, arg) VALUES ('rebuild', '{index:"flat", distance:"cos"}');
CREATE TRIGGER vec_docs_embedding_delete AFTER DELETE ON vec_docs BEGIN DELETE FROM vec_docs_embedding WHERE rowid = old.id; END;
SQL},
];
#run check_migrations(Type.[Vec_Doc], VEC_MIGRATIONS);
#run check_sql(VEC_SCHEMA, "delete from vec_points_colour where rowid = ?");

checked_sql_reaches_vector_tables :: (t: *Test) {
    db := vec_db();
    defer close(*db);
    f := Floats.{21};
    a := doc(*f, "a", 2020);
    insert_id(db, a);
    insert_id(db, doc(*f, "b", 2021));
    rows, err := fetch_checked(db, VEC_SCHEMA, Near_Row, "select d.id, d.title, v.distance as dist from vec_docs_embedding(?, 2) v join vec_docs d on d.id = v.rowid order by v.distance", a.embedding);
    defer free_rows(rows);
    expect(err.kind == .NONE && rows.count == 2 && rows[0].title == "a" && abs(rows[0].dist) < 1.0e-6, error_text(err));

    // Migrations replayed at run time give a database the models accept.
    fresh := memory_db();
    defer close(*fresh);
    applied, migrate_err := migrate(fresh, VEC_MIGRATIONS);
    expect(migrate_err.kind == .NONE && applied == 1, error_text(migrate_err));
    expect_equal(insert_id(fresh, a).value, 1);
    near := nearest_models(fresh, Vec_Doc, .embedding, a.embedding, k = 1,, temp);
    expect(near.count == 1 && near[0].row.title == "a", "after migrating");
} @test
