// Arrays of float32 as vectors: BLOBs of the floats, in and out, strictly. Nothing here needs the vec1 extension.
#import "Basic";
#import "Extensions/Testing";
#import "sqlite";

// The bytes a vector should be stored as, worked out by hand rather than by the binding.
float_bytes :: (v: [] float32) -> [] u8 {
    out := NewArray(v.count * 4, u8,, temp);
    for f, i: v {
        bits := (cast(*u32) *f).*;
        for b: 0..3 out[i * 4 + b] = cast,no_check(u8) (bits >> cast(u32) (8 * b));    // Every target is little-endian.
    }
    return out;
}

every_array_of_float32_binds_as_its_bytes :: (t: *Test) {
    db := open_sqlite(":memory:");
    defer close(*db);
    fixed := float32.[1.5, -2, 0.25];
    view: [] float32 = fixed;
    dynamic: [..] float32;
    dynamic.allocator = temp;
    array_add(*dynamic, ..fixed);
    want := float_bytes(fixed);

    q := prepare(db, "select ?");
    defer close(*q);
    for 0..2 {
        if it == 0 expect_equal(bind(q, 1, fixed).kind, Sqlite_Error_Kind.NONE);
        if it == 1 expect_equal(bind(q, 1, view).kind, Sqlite_Error_Kind.NONE);
        if it == 2 expect_equal(bind(q, 1, dynamic).kind, Sqlite_Error_Kind.NONE);
        for row: rows(*q) {
            expect_equal(column_type(row, 0), Sqlite_Column_Type.BLOB);
            expect_equal(column(row, 0, [] u8), want);
        }
    }
    // Through ..Any, by name, and from a struct member.
    expect_equal(query_value(db, [] u8, "select ?", fixed,, temp), want);
    expect_equal(query_value(db, [] u8, "select ?", view,, temp), want);
    named := prepare(db, "select :v");
    defer close(*named);
    expect_equal(bind(named, ":v", fixed).kind, Sqlite_Error_Kind.NONE);
    for row: rows(*named) expect_equal(column(row, 0, [] u8), want);
    Holder :: struct { v: [3] float32; }
    expect_equal(bind_struct(named, Holder.{fixed}).kind, Sqlite_Error_Kind.NONE);
    for row: rows(*named) expect_equal(column(row, 0, [] u8), want);

    // bind copies, so changing the array afterwards changes nothing; bind_static doesn't copy.
    copied := fixed;
    expect_equal(bind(q, 1, copied).kind, Sqlite_Error_Kind.NONE);
    copied[0] = 99;
    for row: rows(*q) expect_equal(column(row, 0, [] u8), want);
    expect_equal(bind_static(q, 1, view).kind, Sqlite_Error_Kind.NONE);
    for row: rows(*q) expect_equal(column(row, 0, [] u8), want);

    empty: [] float32;
    expect_equal(query_value(db, int, "select length(?) is 0 and typeof(?1) = 'blob'", empty), 1);
} @test

column_vector_copies_and_checks_the_length :: (t: *Test) {
    db := open_sqlite(":memory:");
    defer close(*db);
    exec(db, "create table v(id integer primary key, data)");
    exec(db, "insert into v values (1, ?), (2, ?), (3, NULL), (4, 'text')", float32.[1, 2, 3], float32.[1, 2]);
    q := prepare(db, "select data from v order by id");
    defer close(*q);
    for row: rows(*q) {
        out: [3] float32;
        out[0] = 7;
        err := column_vector(row, 0, out);
        if it_index == 0 {
            expect_equal(err.kind, Sqlite_Error_Kind.NONE);
            expect(out[0] == 1 && out[1] == 2 && out[2] == 3, "copied");
        } else {
            expect_equal(err.kind, Sqlite_Error_Kind.MISMATCH);
            expect(out[0] == 7, "out is left alone on a failure");
            print("    %\n", error_text(err));
        }
    }
    closed: Sqlite_Stmt;
    out: [1] float32;
    expect_equal(column_vector(closed, 0, out).kind, Sqlite_Error_Kind.MISUSE);
} @test

// A blob that isn't N floats used to leave a [N] float32 member silently zero.
row_as_reads_vectors_and_refuses_the_wrong_length :: (t: *Test) {
    Doc :: struct { id: int; embedding: [3] float32; title: string; }
    db := open_sqlite(":memory:");
    defer close(*db);
    exec(db, "create table docs(id integer primary key, embedding, title)");
    exec(db, "insert into docs values (1, ?, 'right'), (2, ?, 'short'), (3, NULL, 'none')", float32.[0.5, 1, 2], float32.[0.5, 1]);

    right, err := query_row(db, Doc, "select * from docs where id = 1");
    defer free_row(*right);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect(right.embedding[0] == 0.5 && right.embedding[2] == 2 && right.title == "right", tprint("%", right));

    short, short_err := query_row(db, Doc, "select * from docs where id = 2");
    expect_equal(short_err.kind, Sqlite_Error_Kind.MISMATCH);
    expect(contains(short_err.message, "Doc.embedding") && contains(short_err.message, "8 bytes"), short_err.message);
    expect_equal(short.id, 0);    // A failed query_row gives a zero row, as when it finds none.

    none, none_err := query_row(db, Doc, "select * from docs where id = 3");
    defer free_row(*none);
    expect_equal(none_err.kind, Sqlite_Error_Kind.NONE);
    expect(none.embedding[0] == 0 && none.embedding[2] == 0, "NULL reads as zero, as for every type");

    all, all_err := query_all(db, Doc, "select * from docs order by id");
    expect_equal(all_err.kind, Sqlite_Error_Kind.MISMATCH);
    expect_equal(all.count, 0);

    q := prepare(db, "select * from docs order by id");
    defer close(*q);
    for row: rows(*q) {
        doc, row_err := row_as(row, Doc);
        expect_equal(row_err.kind, ifx it_index == 1 then Sqlite_Error_Kind.MISMATCH else .NONE);
        expect_equal(doc.id, it_index + 1);    // The rest of the row is still read.
    }
} @test
