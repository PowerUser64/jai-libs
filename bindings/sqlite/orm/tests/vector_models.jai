// @vector members inside `using` and @flatten structs, update_where setting a vector, Orm_Partial with one, and
// @vector_filter columns. What's stored is read back with raw SQL; nearest neighbours are compared with a brute-force
// search in float64 here. Uses the helpers in vectors.jai.

Vec_Stamp :: struct {
    year:  int;            @vector_filter
    shade: [3] float32;    @vector(3,cos)
}

Vec_Meta :: struct {
    note:      string;
    embedding: [4] float32;    @vector(4,l2)
}

// `shade` is reached through `using`, so its table is vec_nested_shade; `meta.embedding` through @flatten, so it is
// vec_nested_meta_embedding, and its result column in `fetch` is meta_embedding.
Vec_Nested :: struct @table(vec_nested) {
    id:    s64;          @primary_key
    title: string;
    using stamp: Vec_Stamp;
    meta:  Vec_Meta;     @flatten
}

nested_db :: () -> Sqlite_Db {
    err := enable_sqlite_vectors();
    assert(err.kind == .NONE, "%", error_text(err));
    db := memory_db();
    err = create_tables(db, Type.[Vec_Nested, Vec_Doc, Vec_Item]);
    assert(err.kind == .NONE, "%", error_text(err));
    return db;
}

nested :: (f: *Floats, title: string, year: int) -> Vec_Nested {
    n: Vec_Nested;
    n.title = title;
    n.year = year;
    n.meta.note = tprint("note %", title);
    fill_vector(f, n.shade);
    fill_vector(f, n.meta.embedding);
    return n;
}

// Ids sorted nearest first by float64 distance, ties by id: the truth that nearest_models is held to.
Truth :: struct { id: s64; distance: float64; }
sort_truth :: (truth: [] Truth) {
    for i: 1..truth.count - 1 {
        j := i;
        while j > 0 && (truth[j - 1].distance > truth[j].distance || (truth[j - 1].distance == truth[j].distance && truth[j - 1].id > truth[j].id)) {
            swap := truth[j];
            truth[j] = truth[j - 1];
            truth[j - 1] = swap;
            j -= 1;
        }
    }
}

expect_neighbours :: (hits: [] Orm_Neighbor($T), truth: [] Truth, k: int, what: string, loc := #caller_location) {
    wanted := min(k, truth.count);
    expect(hits.count == wanted, tprint("%: % rows, wanted %", what, hits.count, wanted), loc = loc);
    if hits.count != wanted return;
    for hits {
        expect(it.row.id == truth[it_index].id, tprint("%: rank % is %, wanted %", what, it_index, it.row.id, truth[it_index].id), loc = loc);
        expect(abs(it.distance - truth[it_index].distance) < 1.0e-5, tprint("%: distance % vs %", what, it.distance, truth[it_index].distance), loc = loc);
    }
}

vectors_inside_using_and_flatten_are_stored_in_their_own_tables :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    expect_equal(vector_table_name(Vec_Nested, .shade), "vec_nested_shade");
    expect_equal(vector_table_name(Vec_Nested, #code it.stamp.shade), "vec_nested_shade");
    expect_equal(vector_table_name(Vec_Nested, #code it.meta.embedding), "vec_nested_meta_embedding");
    expect_equal(raw_text(db, "select group_concat(name, ',') from (select name from pragma_table_info('vec_nested') order by cid)"), "id,title,year,meta_note");
    expect_equal(raw_text(db, "select group_concat(name, ',') from (select name from pragma_table_info('vec_nested_shade') order by cid)"), "vector,year");
    expect_equal(raw_text(db, "select group_concat(name, ',') from (select name from pragma_table_info('vec_nested_meta_embedding') order by cid)"), "vector,year");
    expect_equal(vector_table_info(db, "vec_nested_shade").metric, Sqlite_Vector_Metric.COSINE);
    expect_equal(vector_table_info(db, "vec_nested_meta_embedding").metric, Sqlite_Vector_Metric.L2);

    f := Floats.{404};
    a := nested(*f, "a", 2020);
    stored, err := insert(db, a);
    defer free_row(*stored);
    expect(err.kind == .NONE && stored.id == 1, error_text(err));
    expect(same_floats(stored.shade, a.shade) && same_floats(stored.meta.embedding, a.meta.embedding) && stored.meta.note == "note a", "insert returns both vectors");
    raw, found := stored_vector(db, "vec_nested_shade", 1);
    expect(found && same_floats(raw, a.shade), "the shade is in vec_nested_shade");
    raw, found = stored_vector(db, "vec_nested_meta_embedding", 1);
    expect(found && same_floats(raw, a.meta.embedding), "meta.embedding is in vec_nested_meta_embedding");

    b := nested(*f, "b", 2021);
    b_id := insert_id(db, b);
    got, was_found, find_err := find(db, Vec_Nested, b_id.value);
    defer free_row(*got);
    expect(find_err.kind == .NONE && was_found && got.title == "b" && got.year == 2021 && got.meta.note == "note b", error_text(find_err));
    expect(same_floats(got.shade, b.shade) && same_floats(got.meta.embedding, b.meta.embedding), "find reads both vectors");

    changed := got;
    fill_vector(*f, changed.shade);
    fill_vector(*f, changed.meta.embedding);
    expect_equal(update(db, changed).kind, Sqlite_Error_Kind.NONE);
    raw, found = stored_vector(db, "vec_nested_shade", b_id.value);
    expect(found && same_floats(raw, changed.shade), "update replaces the shade");
    raw, found = stored_vector(db, "vec_nested_meta_embedding", b_id.value);
    expect(found && same_floats(raw, changed.meta.embedding), "update replaces meta.embedding");

    joined, joined_err := fetch(db, Vec_Nested, "select d.*, s.vector as shade, e.vector as meta_embedding from vec_nested d join vec_nested_shade s on s.rowid = d.id join vec_nested_meta_embedding e on e.rowid = d.id order by d.id");
    defer free_rows(joined);
    expect(joined_err.kind == .NONE && joined.count == 2, error_text(joined_err));
    if joined.count == 2 expect(same_floats(joined[0].shade, a.shade) && same_floats(joined[1].meta.embedding, changed.meta.embedding), "fetch by column names");

    expect_equal(delete_by_id(db, Vec_Nested, 1).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_nested_shade"), 1);
    expect_equal(raw_int(db, "select count(*) from vec_nested_meta_embedding"), 1);
} @test

nearest_models_searches_nested_vectors :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    f := Floats.{77};
    rows: [150] Vec_Nested;
    tx := begin(db);
    for * rows {
        it.* = nested(*f, "n", 2010 + it_index % 15);
        it.id = insert_id(db, it.*).value;
    }
    commit(*tx);
    for q: 0..7 {
        shade_query: [3] float32;
        meta_query: [4] float32;
        fill_vector(*f, shade_query);
        fill_vector(*f, meta_query);
        since := 2018;
        shade_truth, meta_truth: [..] Truth;
        shade_truth.allocator, meta_truth.allocator = temp, temp;
        for rows {
            array_add(*shade_truth, .{it.id, cos_distance(it.shade, shade_query)});
            if it.year >= since array_add(*meta_truth, .{it.id, l2_distance(it.meta.embedding, meta_query)});
        }
        sort_truth(shade_truth);
        sort_truth(meta_truth);
        shades, err := nearest_models(db, Vec_Nested, .shade, shade_query, k = 7,, temp);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, error_text(err));
        expect_neighbours(shades, shade_truth, 7, tprint("shade, query %", q));
        metas, meta_err := nearest_models(db, Vec_Nested, #code it.meta.embedding, meta_query, k = 6, where = (#code it.year >= since),, temp);
        expect_equal(meta_err.kind, Sqlite_Error_Kind.NONE, error_text(meta_err));
        expect_neighbours(metas, meta_truth, 6, tprint("meta.embedding, query %", q));
        for metas expect(it.row.year >= since && same_floats(it.row.meta.embedding, rows[it.row.id - 1].meta.embedding) && same_floats(it.row.shade, rows[it.row.id - 1].shade), "whole rows");
    }
} @test

// ---- update_where setting a vector --------------------------------------------------------------------------------

update_where_sets_vectors_on_the_rows_it_matches :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    f := Floats.{2024};
    docs: [12] Vec_Doc;
    for * docs {
        it.* = doc(*f, tprint("d%", it_index), 2018 + it_index % 6);    // Years 2018 to 2023, twice each.
        it.id = insert_id(db, it.*).value;
    }
    // Every row, as a raw read: title, year and vector.
    expect_rows :: (db: Sqlite_Db, docs: [] Vec_Doc, what: string, loc := #caller_location) {
        expect_equal(raw_int(db, "select count(*) from vec_docs"), docs.count, what, loc = loc);
        expect_equal(raw_int(db, "select count(*) from vec_docs_embedding"), docs.count, what, loc = loc);
        for docs {
            expect_equal(raw_text(db, "select title || ' ' || year from vec_docs where id = ?", it.id), tprint("% %", it.title, it.year), what, loc = loc);
            raw, found := stored_vector(db, "vec_docs_embedding", it.id);
            expect(found && same_floats(raw, it.embedding), tprint("%: the vector of row %", what, it.id), loc = loc);
        }
    }

    // A vector alone, on the rows from 2022 on.
    v: [8] float32;
    fill_vector(*f, v);
    since := 2022;
    n, err := update_where(db, Vec_Doc, #code it.embedding = v, #code it.year >= since);
    expect(err.kind == .NONE && n == 4, tprint("% %", n, error_text(err)));
    for * docs if it.year >= 2022 it.embedding = v;
    expect_rows(db, docs, "vector only");

    // A vector and a column together, from a slice. The match is decided before the column changes.
    w: [8] float32;
    fill_vector(*f, w);
    slice: [] float32 = w;
    n, err = update_where(db, Vec_Doc, #code { it.year = 1999; it.embedding = slice; }, #code it.year == 2019);
    expect(err.kind == .NONE && n == 2, tprint("% %", n, error_text(err)));
    for * docs if it.year == 2019 { it.year = 1999; it.embedding = w; }
    expect_rows(db, docs, "vector and year");

    // The key and the vector at once: the vector goes with the row to its new key.
    x: [8] float32;
    fill_vector(*f, x);
    old_id := docs[0].id;
    n, err = update_where(db, Vec_Doc, #code { it.id = 900; it.embedding = x; }, #code it.id == old_id);
    expect(err.kind == .NONE && n == 1, tprint("% %", n, error_text(err)));
    docs[0].id = 900;
    docs[0].embedding = x;
    expect_rows(db, docs, "key and vector");
    _, has := stored_vector(db, "vec_docs_embedding", old_id);
    expect(!has, "nothing under the old key");

    // A row written without the ORM has no vector, and gets one.
    exec(db, "insert into vec_docs(id, title, year) values (50, 'raw', 1900)");
    n, err = update_where(db, Vec_Doc, #code it.embedding = v, #code it.title == "raw");
    expect(err.kind == .NONE && n == 1, tprint("% %", n, error_text(err)));
    raw, found := stored_vector(db, "vec_docs_embedding", 50);
    expect(found && same_floats(raw, v), "the raw row's new vector");
    delete_by_id(db, Vec_Doc, 50);

    // No match: nothing written, a count of 0.
    n, err = update_where(db, Vec_Doc, #code it.embedding = x, #code it.year > 3000);
    expect(err.kind == .NONE && n == 0, tprint("% %", n, error_text(err)));
    expect_rows(db, docs, "no match");

    // A slice of the wrong length, or a NaN, changes nothing at all.
    short := float32.[1, 2, 3];
    short_slice: [] float32 = short;
    n, err = update_where(db, Vec_Doc, #code { it.year = 1; it.embedding = short_slice; }, #code it.year >= 2020);
    expect(err.kind == .RANGE && n == 0 && contains(err.message, "Vec_Doc.embedding holds 8 floats"), error_text(err));
    zero: float32 = 0;
    bad := v;
    bad[3] = zero / zero;
    n, err = update_where(db, Vec_Doc, #code { it.year = 1; it.embedding = bad; }, #code it.year >= 2020);
    expect(err.kind != .NONE && n == 0 && contains(err.message, "vec_docs.embedding"), error_text(err));
    expect_rows(db, docs, "after the failures");

    // update_all, and a vector inside @flatten.
    y: [8] float32;
    fill_vector(*f, y);
    n, err = update_all(db, Vec_Doc, #code it.embedding = y);
    expect(err.kind == .NONE && n == docs.count, tprint("% %", n, error_text(err)));
    for * docs it.embedding = y;
    expect_rows(db, docs, "update_all");

    a := insert_id(db, nested(*f, "a", 2020));
    b := insert_id(db, nested(*f, "b", 2021));
    m := float32.[0.25, -0.5, 1, 2];
    n, err = update_where(db, Vec_Nested, #code { it.meta.embedding = m; it.meta.note = "set"; }, #code it.id == b.value);
    expect(err.kind == .NONE && n == 1, tprint("% %", n, error_text(err)));
    raw, found = stored_vector(db, "vec_nested_meta_embedding", b.value);
    expect(found && same_floats(raw, m), "meta.embedding set");
    expect_equal(raw_text(db, "select meta_note from vec_nested where id = ?", b.value), "set");
    other, other_found := stored_vector(db, "vec_nested_meta_embedding", a.value);
    expect(other_found && !same_floats(other, m), "the other row keeps its own");
} @test

// ---- Orm_Partial with a vector ------------------------------------------------------------------------------------

Vec_Doc_Vector :: Orm_Partial(Vec_Doc, "id, embedding");
Vec_Doc_Title  :: Orm_Partial(Vec_Doc, "title, embedding");    // Without the key: its vectors are found by the model's.

partials_read_update_and_search_vectors :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    f := Floats.{31};
    docs: [40] Vec_Doc;
    for * docs {
        it.* = doc(*f, tprint("t%", it_index), 2000 + it_index);
        it.id = insert_id(db, it.*).value;
    }

    keyed, err := select(db, Vec_Doc_Vector, #code it.id <= 3, order_by = #code it.id);
    defer free_rows(keyed);
    expect(err.kind == .NONE && keyed.count == 3, error_text(err));
    for keyed expect(it.id == docs[it_index].id && same_floats(it.embedding, docs[it_index].embedding), tprint("partial row %", it_index));

    titled, titled_err := select(db, Vec_Doc_Title, #code it.title == "t5");
    defer free_rows(titled);
    expect(titled_err.kind == .NONE && titled.count == 1, error_text(titled_err));
    if titled.count expect(titled[0].title == "t5" && same_floats(titled[0].embedding, docs[5].embedding), "a partial without the key reads its vector");

    // update through the partial replaces the vector and leaves the other columns.
    change: Vec_Doc_Vector;
    change.id = docs[7].id;
    fill_vector(*f, change.embedding);
    expect_equal(update(db, change).kind, Sqlite_Error_Kind.NONE);
    docs[7].embedding = change.embedding;
    raw, found := stored_vector(db, "vec_docs_embedding", docs[7].id);
    expect(found && same_floats(raw, change.embedding), "update(partial) wrote the vector");
    expect_equal(raw_text(db, "select title || ' ' || year from vec_docs where id = ?", docs[7].id), "t7 2007");

    // update_where on a partial.
    v: [8] float32;
    fill_vector(*f, v);
    n, uw_err := update_where(db, Vec_Doc_Title, #code it.embedding = v, #code it.title == "t9");
    expect(uw_err.kind == .NONE && n == 1, error_text(uw_err));
    docs[9].embedding = v;
    raw, found = stored_vector(db, "vec_docs_embedding", docs[9].id);
    expect(found && same_floats(raw, v), "update_where(partial) wrote the vector");

    for q: 0..4 {
        query: [8] float32;
        fill_vector(*f, query);
        truth: [..] Truth;
        truth.allocator = temp;
        for docs if it.year >= 2010 array_add(*truth, .{it.id, cos_distance(it.embedding, query)});
        sort_truth(truth);
        since := 2010;
        hits, hits_err := nearest_models(db, Vec_Doc_Title, .embedding, query, k = 4, where = (#code it.title >= "t"),, temp);
        expect_equal(hits_err.kind, Sqlite_Error_Kind.NONE, error_text(hits_err));
        // Vec_Doc_Title has no id, so its rows are matched to the truth by title.
        all: [..] Truth;
        all.allocator = temp;
        for docs array_add(*all, .{it.id, cos_distance(it.embedding, query)});
        sort_truth(all);
        expect_equal(hits.count, 4);
        for hits {
            expect_equal(it.row.title, tprint("t%", all[it_index].id - 1), tprint("query % rank %", q, it_index));
            expect(abs(it.distance - all[it_index].distance) < 1.0e-5, "distance");
        }
        keyed_hits, keyed_err := nearest_models(db, Vec_Doc_Vector, .embedding, query, k = 4, where = (#code it.id > 10),, temp);
        expect_equal(keyed_err.kind, Sqlite_Error_Kind.NONE, error_text(keyed_err));
        expect_neighbours(keyed_hits, truth, 4, tprint("keyed partial, query %", q));
    }
} @test

// ---- @vector_filter -----------------------------------------------------------------------------------------------

Vec_Lang :: enum u8 { EN; FR; DE; }

Vec_Item :: struct @table(vec_items) {
    id:       s64;                  @primary_key
    category: int;                  @vector_filter
    lang:     string;               @vector_filter
    price:    float64;              @vector_filter
    rating:   Orm_Nullable(int);    @vector_filter
    kind:     Vec_Lang;             @vector_filter @as_text
    name:     string;
    embedding: [8] float32;         @vector(8,l2)
}

LANGS :: string.["en", "fr", "de"];

item :: (f: *Floats, i: int) -> Vec_Item {
    x: Vec_Item;
    x.category = i % 7;
    x.lang = LANGS[i % 3];
    x.price = cast(float64) (i % 50) + 0.5;
    if i % 4 x.rating = some(i % 5);
    x.kind = cast(Vec_Lang) (i % 3);
    x.name = tprint("item %", i);
    fill_vector(f, x.embedding);
    return x;
}

// The copies in the vector table, as text, and the same columns of the model's table.
copies :: (db: Sqlite_Db, id: s64) -> string {
    return raw_text(db, "select quote(category) || ',' || quote(lang) || ',' || quote(price) || ',' || quote(rating) || ',' || quote(kind) from vec_items_embedding where rowid = ?", id);
}
originals :: (db: Sqlite_Db, id: s64) -> string {
    return raw_text(db, "select quote(category) || ',' || quote(lang) || ',' || quote(price) || ',' || quote(rating) || ',' || quote(kind) from vec_items where id = ?", id);
}

expect_copies_in_step :: (db: Sqlite_Db, what: string, loc := #caller_location) {
    expect_equal(raw_int(db, "select count(*) from vec_items"), raw_int(db, "select count(*) from vec_items_embedding"), what, loc = loc);
    stale := raw_int(db, #string SQL
        select count(*) from vec_items i left join vec_items_embedding v on v.rowid = i.id
        where v.rowid is null or v.category is not i.category or v.lang is not i.lang or v.price is not i.price
           or v.rating is not i.rating or v.kind is not i.kind
           or typeof(v.category) <> typeof(i.category) or typeof(v.price) <> typeof(i.price) or typeof(v.lang) <> typeof(i.lang)
    SQL);
    expect_equal(stale, 0, tprint("%: rows whose copies differ", what), loc = loc);
}

vector_filter_columns_are_copied_and_kept_in_step :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    expect_equal(raw_text(db, "select group_concat(name, ',') from (select name from pragma_table_info('vec_items_embedding') order by cid)"), "vector,category,lang,price,rating,kind");
    f := Floats.{8};
    first := item(*f, 1);
    stored, err := insert(db, first);
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, error_text(err));
    expect_equal(copies(db, 1), "1,'fr',1.5,1,'FR'");
    second := item(*f, 4);    // rating NULL
    second_id := insert_id(db, second).value;
    expect_equal(copies(db, second_id), "4,'fr',4.5,NULL,'FR'");
    many: [20] Vec_Item;
    for * many it.* = item(*f, it_index + 10);
    expect_equal(insert_many(db, many).kind, Sqlite_Error_Kind.NONE);
    expect_copies_in_step(db, "after inserts");

    // Every way of changing a row.
    changed := stored;
    changed.category = 99;
    changed.lang = "xx";
    changed.rating = .{};
    expect_equal(update(db, changed).kind, Sqlite_Error_Kind.NONE);
    expect_equal(copies(db, 1), "99,'xx',1.5,NULL,'FR'");
    n := update_where(db, Vec_Item, #code { it.price += 100; it.kind = .DE; }, #code it.category == 3);
    expect(n == 3, tprint("% rows", n));
    expect_copies_in_step(db, "after update_where");
    up, up_err := upsert(db, changed, #code it.id, set = #code it.lang = "set by upsert");
    defer free_row(*up);
    expect_equal(up_err.kind, Sqlite_Error_Kind.NONE, error_text(up_err));
    expect_equal(copies(db, 1), "99,'set by upsert',1.5,NULL,'FR'");
    exec(db, "update vec_items set category = category + 1000 where id % 2 = 0");
    expect_copies_in_step(db, "after raw SQL");
    moved := update_where(db, Vec_Item, #code { it.id = 777; it.category = -1; }, #code it.id == second_id);
    expect_equal(moved, 1);
    expect_equal(copies(db, 777), "-1,'fr',4.5,NULL,'FR'");
    expect_copies_in_step(db, "after a key change");
    tx := begin(db);
    exec(db, "update vec_items set lang = 'rolled back'");
    rollback(*tx);
    expect_copies_in_step(db, "after a rollback");
    expect_equal(copies(db, 777), "-1,'fr',4.5,NULL,'FR'");
    expect_equal(originals(db, 777), copies(db, 777));
} @test

nearest_models_with_vector_filters_matches_brute_force :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    f := Floats.{555};
    items: [700] Vec_Item;
    tx := begin(db);
    for * items {
        it.* = item(*f, it_index);
        it.id = insert_id(db, it.*).value;
    }
    commit(*tx);

    for q: 0..5 {
        query: [8] float32;
        fill_vector(*f, query);
        check :: (hits: [] Orm_Neighbor(Vec_Item), err: Sqlite_Error, items: [] Vec_Item, query: [8] float32, keep: (Vec_Item) -> bool, what: string, k: int, loc := #caller_location) {
            expect_equal(err.kind, Sqlite_Error_Kind.NONE, tprint("%: %", what, error_text(err)), loc = loc);
            truth: [..] Truth;
            truth.allocator = temp;
            for items if keep(it) array_add(*truth, .{it.id, l2_distance(it.embedding, query)});
            sort_truth(truth);
            expect_neighbours(hits, truth, k, what, loc = loc);
            for hits expect(keep(it.row) && it.row.name == items[it.row.id - 1].name, tprint("%: the row matches and is whole", what), loc = loc);
        }
        c := 3;
        hits, err := nearest_models(db, Vec_Item, .embedding, query, k = 5, where = (#code it.category == c),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.category == 3; }, tprint("category, query %", q), 5);
        limit: float64 = 10;
        lang := "de";
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 5, where = (#code it.price < limit && it.lang == lang),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.price < 10 && it.lang == "de"; }, tprint("price and lang, query %", q), 5);
        big: u64 = 0xffff_ffff_ffff_ffff;
        _, big_error := nearest_models(db, Vec_Item, .embedding, query, k = 5, where = (#code it.category < big),, temp);
        expect_equal(big_error.kind, Sqlite_Error_Kind.MISMATCH);
        big = 2;
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 5, where = (#code it.category < big),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.category < 2; }, tprint("a small u64, query %", q), 5);
        list := int.[1, 5];
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 8, where = (#code in(it.category, list) && it.rating == null),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return (it.category == 1 || it.category == 5) && !it.rating.has_value; }, tprint("in and null, query %", q), 8);
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 6, where = (#code it.kind == .FR && it.rating != null && it.rating.value >= 3),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.kind == .FR && it.rating.has_value && it.rating.value >= 3; }, tprint("enum as text and rating, query %", q), 6);
        // Not all of it can be done inside the search: <> and a column without @vector_filter are checked afterwards.
        name := "item 42";
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 5, where = (#code it.category != 2 && it.name != name && it.price + 1 > 20),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.category != 2 && it.name != "item 42" && it.price + 1 > 20; }, tprint("mixed, query %", q), 5);
        // More than match: every match.
        hits, err = nearest_models(db, Vec_Item, .embedding, query, k = 50, where = (#code it.category == 6 && it.lang == "en" && it.price < 20),, temp);
        check(hits, err, items, query, (it: Vec_Item) -> bool { return it.category == 6 && it.lang == "en" && it.price < 20; }, tprint("few, query %", q), 50);
    }

    // A trained index keeps the copies. With full vectors in each bucket and every bucket searched, it is exact.
    err := train_vector_index(db, vector_table_name(Vec_Item, .embedding), .{buckets = 4, quantizer = .NONE});
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, error_text(err));
    expect(vector_table_info(db, "vec_items_embedding").index == .TRAINED, "trained");
    expect_copies_in_step(db, "after training");
    for q: 0..5 {
        query: [8] float32;
        fill_vector(*f, query);
        c := q;
        hits, hits_err := nearest_models(db, Vec_Item, .embedding, query, k = 5, nprobe = 4, where = (#code it.category == c && it.lang != "en"),, temp);
        expect_equal(hits_err.kind, Sqlite_Error_Kind.NONE, error_text(hits_err));
        truth: [..] Truth;
        truth.allocator = temp;
        for items if it.category == q && it.lang != "en" array_add(*truth, .{it.id, l2_distance(it.embedding, query)});
        sort_truth(truth);
        expect_neighbours(hits, truth, 5, tprint("trained, query %", q));
    }
} @test

// The plan for a filtered search shows what vec1 applies itself, in its index string after `INDEX 5:P`: one letter
// for the operator (A is =, B <, E >=, G IS NULL, I IN) and two hex digits for the metadata column. Comparisons on
// other columns aren't there, and are applied after vec1 proposes a row.
vector_filters_are_applied_inside_the_search :: (t: *Test) {
    db := nested_db();
    defer close(*db);
    index_of :: (db: Sqlite_Db, sql: string) -> string {
        q, err := prepare(db, tprint("EXPLAIN QUERY PLAN %", sql));
        assert(err.kind == .NONE, "% in %", err.message, sql);
        defer close(*q);
        out := "";
        all := "";
        for row: rows(*q) {
            detail := column(row, 3, string);
            all = tprint("%1%2; ", all, detail);
            if begins_with(detail, "SCAN v VIRTUAL TABLE INDEX 5:") out = copy_string(slice(detail, 29, detail.count - 29),, temp);
        }
        return ifx out then out else all;
    }
    c := 3;
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code it.category == c && it.lang == "en")), "PA00A01");
    name := "x";
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code it.name == name)), "P");
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code it.price >= 1.0 && it.price < 2.0 && it.name == name)), "PE02B02");
    list := int.[1, 2];
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code in(it.category, list) && it.rating == null)), "PI00G03");
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code it.kind == .DE)), "PA04");
    r: Orm_Nullable(int);
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code is_same(it.rating, r) && it.rating != null)), "PF03H03");
    // Not pushed: <>, and arithmetic on the column.
    expect_equal(index_of(db, nearest_models_sql(Vec_Item, .embedding, #code it.category != c || it.price + 1 > 2)), "P");
} @test

// A vec1 table can't gain columns: the planner says so instead of changing it, and the README's recipe remakes it.
Vec_Item_Before :: struct @table(vec_items) {
    id:       s64;                  @primary_key
    category: int;
    lang:     string;
    price:    float64;
    rating:   Orm_Nullable(int);
    kind:     Vec_Lang;             @as_text
    name:     string;
    embedding: [8] float32;         @vector(8,l2)
}

the_planner_blocks_a_change_of_vector_filters :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db := memory_db();
    defer close(*db);
    expect_equal(create_table(db, Vec_Item_Before).kind, Sqlite_Error_Kind.NONE);
    f := Floats.{6};
    before: [5] Vec_Item_Before;
    for * before {
        i := item(*f, it_index);
        it.category, it.lang, it.price, it.rating, it.kind, it.name, it.embedding = i.category, i.lang, i.price, i.rating, i.kind, i.name, i.embedding;
        it.id = insert_id(db, it.*).value;
    }
    plan, err := plan_schema(db, Type.[Vec_Item]);
    defer free_plan(*plan);
    expect(err.kind == .NONE && plan.steps.count == 1 && plan.steps[0].kind == .BLOCKED && contains(plan.steps[0].note, "(vector)") && contains(plan.steps[0].note, "(vector,category,lang,price,rating,kind)"), tprint("% %", err.message, plan.steps));
    check_err := check_schema(db, Type.[Vec_Item]);
    expect(check_err.kind == .SCHEMA && contains(check_err.message, "BLOCKED"), error_text(check_err));

    // The recipe from the README.
    recipe := #string SQL
        CREATE VIRTUAL TABLE vec_items_embedding_new USING vec1(vector, category, lang, price, rating, kind);
        INSERT INTO vec_items_embedding_new(cmd, arg) VALUES ('rebuild', '{index:"flat", distance:"l2"}');
        INSERT INTO vec_items_embedding_new(rowid, vector, category, lang, price, rating, kind)
            SELECT v.rowid, v.vector, i.category, i.lang, i.price, i.rating, i.kind FROM vec_items_embedding v JOIN vec_items i ON i.id = v.rowid;
        DROP TRIGGER vec_items_embedding_delete;
        DROP TRIGGER vec_items_embedding_key;
        DROP TABLE vec_items_embedding;
        ALTER TABLE vec_items_embedding_new RENAME TO vec_items_embedding;
    SQL
    recipe_err := exec(db, recipe);
    expect_equal(recipe_err.kind, Sqlite_Error_Kind.NONE, error_text(recipe_err));
    expect_equal(create_table(db, Vec_Item).kind, Sqlite_Error_Kind.NONE);    // Makes the new trigger.
    expect_equal(check_schema(db, Type.[Vec_Item]).kind, Sqlite_Error_Kind.NONE);
    expect_copies_in_step(db, "after the recipe");
    for before {
        raw, found := stored_vector(db, "vec_items_embedding", it.id);
        expect(found && same_floats(raw, it.embedding), "the vectors survive");
    }
    exec(db, "update vec_items set category = 40");
    expect_copies_in_step(db, "after the recipe, an update");
    hits := nearest_models(db, Vec_Item, .embedding, before[2].embedding, k = 1, where = (#code it.category == 40),, temp);
    expect(hits.count == 1 && hits[0].row.id == before[2].id && hits[0].distance == 0, tprint("%", hits));
} @test

VEC_FILTER_MIGRATIONS :: Orm_Migration.[
    .{1, "0001_items.sql", #string SQL
CREATE TABLE vec_items (id INTEGER PRIMARY KEY, category INTEGER NOT NULL, lang TEXT NOT NULL, price REAL NOT NULL, rating INTEGER, kind TEXT NOT NULL, name TEXT NOT NULL) STRICT;
CREATE VIRTUAL TABLE vec_items_embedding USING vec1(vector, category, lang, price, rating, kind);
INSERT INTO vec_items_embedding(cmd, arg) VALUES ('rebuild', '{index:"flat", distance:"l2"}');
CREATE TRIGGER vec_items_embedding_delete AFTER DELETE ON vec_items BEGIN DELETE FROM vec_items_embedding WHERE rowid = old.id; END;
CREATE TRIGGER vec_items_embedding_key AFTER UPDATE OF id, category, lang, price, rating, kind ON vec_items BEGIN UPDATE vec_items_embedding SET rowid = new.id, category = new.category, lang = new.lang, price = new.price, rating = new.rating, kind = new.kind WHERE rowid = old.id; END;
SQL},
];
#run check_migrations(Type.[Vec_Item], VEC_FILTER_MIGRATIONS);

migrations_give_vector_filters :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db := memory_db();
    defer close(*db);
    applied, err := migrate(db, VEC_FILTER_MIGRATIONS);
    expect(err.kind == .NONE && applied == 1, error_text(err));
    expect_equal(check_schema(db, Type.[Vec_Item]).kind, Sqlite_Error_Kind.NONE);
    f := Floats.{9};
    for 0..9 insert_id(db, item(*f, it));
    update_where(db, Vec_Item, #code it.lang = "changed", #code it.category < 3);
    expect_copies_in_step(db, "migrated");
} @test

// A foreign key's action is an UPDATE too, so the trigger keeps a copied Orm_Id in step.
Vec_Owned :: struct @table(vec_owned) {
    id:        s64;                         @primary_key
    org:       Orm_Nullable(Orm_Id(Org));   @on_delete(set_null) @vector_filter
    embedding: [2] float32;                 @vector(2,l2)
}

vector_filter_copies_follow_foreign_key_actions :: (t: *Test) {
    assert(enable_sqlite_vectors().kind == .NONE);
    db := memory_db();
    defer close(*db);
    expect_equal(create_tables(db, Type.[Org, Vec_Owned]).kind, Sqlite_Error_Kind.NONE);
    acme := insert_id(db, Org.{name = "Acme"});
    globex := insert_id(db, Org.{name = "Globex"});
    for 0..5 insert_id(db, Vec_Owned.{org = some(ifx it % 2 then acme else globex), embedding = .[cast(float32) it, 0]});
    expect_equal(raw_int(db, "select count(*) from vec_owned_embedding where org = ?", acme.value), 3);
    expect_equal(delete_by_id(db, Org, acme.value).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from vec_owned where org is null"), 3);
    expect_equal(raw_int(db, "select count(*) from vec_owned_embedding where org is null"), 3);
    expect_equal(raw_int(db, "select count(*) from vec_owned_embedding where org = ?", globex.value), 3);
    orphans := nearest_models(db, Vec_Owned, .embedding, float32.[5, 0], k = 10, where = (#code it.org == null),, temp);
    expect(orphans.count == 3 && orphans[0].row.id == 6 && orphans[0].distance == 0, tprint("%", orphans));
} @test
