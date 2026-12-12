// Shared by the tests of @vector members: vectors.jai, vector_models.jai and vector_realworld.jai. No tests in here, so that each of those files compiles
// with this one and helpers.jai alone.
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
