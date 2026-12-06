// Shared by the vector tests. All data is generated here from fixed seeds, and every expected answer is computed here,
// in float64, without SQLite.
#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "sqlite";
#import "sqlite/vector";

// A connection with vec1. Enabling is process-wide and idempotent, so every test may do it.
vector_db :: () -> Sqlite_Db {
    err := enable_sqlite_vectors();
    assert(err.kind == .NONE, "%", error_text(err));
    db, open_err := open_sqlite(":memory:");
    assert(open_err.kind == .NONE, "%", error_text(open_err));
    return db;
}

ok :: (err: Sqlite_Error, loc := #caller_location) {
    expect(err.kind == .NONE, error_text(err), loc = loc);
}

// xorshift64, so a failure reproduces.
Xorshift :: struct { state: u64; }
next_u64 :: (r: *Xorshift) -> u64 {
    x := r.state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    r.state = x;
    return x;
}
uniform :: (r: *Xorshift) -> float64 { return cast(float64) (next_u64(r) >> 11) / cast(float64) (1 << 53); }
gauss :: (r: *Xorshift) -> float64 {
    u := uniform(r);
    if u < 1.0e-12 u = 1.0e-12;
    return sqrt(-2 * log(u)) * cos(2 * PI64 * uniform(r));
}

// `n` vectors of `d` dimensions, one after another, around `clusters` random centres. In context.allocator.
make_vectors :: (n: int, d: int, clusters: int, seed: u64, spread: float64 = 0.35) -> [] float32 {
    r := Xorshift.{seed};
    centres := NewArray(clusters * d, float64,, temp);
    for * centres it.* = gauss(*r);
    data := NewArray(n * d, float32);
    for i: 0..n - 1 {
        c := cast(int) (next_u64(*r) % cast(u64) clusters);
        for j: 0..d - 1 data[i * d + j] = cast(float32) (centres[c * d + j] + spread * gauss(*r));
    }
    return data;
}

// Row `i` of `data`, in place.
row :: (data: [] float32, d: int, i: int) -> [] float32 {
    v: [] float32;
    v.data = data.data + i * d;
    v.count = d;
    return v;
}

l2_squared :: (a: [] float32, b: [] float32) -> float64 {
    s: float64;
    for a {
        x := cast(float64) it - cast(float64) b[it_index];
        s += x * x;
    }
    return s;
}

cosine_distance :: (a: [] float32, b: [] float32) -> float64 {
    dot, na, nb: float64;
    for a {
        x := cast(float64) it;
        y := cast(float64) b[it_index];
        dot += x * y;
        na += x * x;
        nb += y * y;
    }
    return 1 - dot / sqrt(na * nb);
}

distance :: (metric: Sqlite_Vector_Metric, a: [] float32, b: [] float32) -> float64 {
    return ifx metric == .COSINE then cosine_distance(a, b) else l2_squared(a, b);
}

// The true `k` nearest rows, rowids counting from 1, nearest first. `keep` limits it to some rows. In temporary storage.
brute_force :: (data: [] float32, d: int, query: [] float32, k: int, metric: Sqlite_Vector_Metric, keep: (rowid: int) -> bool = null) -> [] Sqlite_Neighbor {
    best := NewArray(k, Sqlite_Neighbor,, temp);
    used := 0;
    for i: 0..data.count / d - 1 {
        if keep && !keep(i + 1) continue;
        dist := distance(metric, row(data, d, i), query);
        if used == k && dist >= best[k - 1].distance continue;
        at := ifx used < k then used else k - 1;
        while at > 0 && best[at - 1].distance > dist {
            best[at] = best[at - 1];
            at -= 1;
        }
        best[at] = .{i + 1, dist};
        if used < k used += 1;
    }
    best.count = used;
    return best;
}

// vec1 adds in float32, so its distances differ from float64 ones in the last digits.
close_enough :: (a: float64, b: float64) -> bool {
    return abs(a - b) <= 1.0e-4 * (1 + abs(b));
}

// Same rows, same order, same distances.
expect_same_neighbors :: (got: [] Sqlite_Neighbor, want: [] Sqlite_Neighbor, label: string, loc := #caller_location) {
    expect(got.count == want.count, tprint("%: % rows, wanted %", label, got.count, want.count), loc = loc);
    for got {
        if it_index >= want.count break;
        expect(it.rowid == want[it_index].rowid, tprint("%: rank % is row %, wanted %", label, it_index, it.rowid, want[it_index].rowid), loc = loc);
        expect(close_enough(it.distance, want[it_index].distance), tprint("%: rank % distance %, wanted %", label, it_index, it.distance, want[it_index].distance), loc = loc);
    }
}

// Inserts every vector of `data`, rowids from 1, in one transaction, with `category` set to rowid % 7 when asked.
fill :: (db: Sqlite_Db, table: string, data: [] float32, d: int, with_category := false) {
    tx, err := begin(db);
    ok(err);
    defer rollback(*tx);
    sql := ifx with_category then tprint("insert into %(rowid, vector, category) values (?, ?, ?)", table) else tprint("insert into %(rowid, vector) values (?, ?)", table);
    insert, prepare_err := prepare(db, sql);
    ok(prepare_err);
    defer close(*insert);
    for i: 0..data.count / d - 1 {
        if with_category ok(exec(insert, i + 1, row(data, d, i), (i + 1) % 7));
        else             ok(exec(insert, i + 1, row(data, d, i)));
    }
    ok(commit(*tx));
}

// Each test gets its own path, since tests may run in any order.
scratch_path :: (name: string) -> string {
    folder := tprint("%../../target/test-scratch", #filepath);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    path := tprint("%/%", folder, name);
    remove_database(path);
    return path;
}

remove_database :: (path: string) {
    for string.["", "-wal", "-shm", "-journal"] {
        file := tprint("%1%2", path, it);
        if file_exists(file) file_delete(file);
    }
}
