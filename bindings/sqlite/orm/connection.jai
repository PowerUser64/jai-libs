// Connections with an optional statement cache. Every ORM call accepts a plain Sqlite_Db (prepares and finalizes each time) or
// an Orm_Database (reuses statements).

#scope_export

// A connection that remembers prepared statements. It is a `Sqlite_Db` for every call in `sqlite`, and it stays valid when
// copied, since the cache is behind a pointer. It belongs to one thread at a time.
Orm_Database :: struct {
    using #as db: Sqlite_Db;
    cache: *Statement_Cache;
}

// What a [Orm_Database] remembers. Its counters are there to look at.
Statement_Cache :: struct {
    entries: [] Cached_Statement;
    used: int;
    clock: s64;
    prepares: int;    // Statements compiled. Exposed so tests and users can see what the cache does.
    hits: int;        // Calls that reused one.
    evictions: int;
    allocator: Allocator;
}

// One entry in a [Statement_Cache].
Cached_Statement :: struct {
    sql: string;
    stmt: Sqlite_Stmt;
    last_used: s64;
}

// Opens a connection for ORM use: foreign keys on, a busy timeout, and a statement cache of `cache_capacity` entries
// (0 for none). `wal` turns on write-ahead logging, for a file on a local disk: use it when several connections share one. Check the error, then
// `defer close(*db);`, which is safe to call twice.
open_database :: (path: string, flags: Sqlite_Open_Flags = Sqlite_Open_Flags.READWRITE | .CREATE, cache_capacity := 128, foreign_keys := true, wal := false, busy_milliseconds := 5000) -> Orm_Database, Sqlite_Error {
    d: Orm_Database;
    handle, err := open_sqlite(path, flags);
    if err.kind return d, err;
    d.db = handle;
    err = configure(d.db, foreign_keys = foreign_keys, wal = wal, busy_milliseconds = busy_milliseconds);
    if err.kind {
        close(*d.db);
        return d, err;
    }
    if cache_capacity > 0 {
        d.cache = New(Statement_Cache);
        d.cache.allocator = context.allocator;
        d.cache.entries = NewArray(cache_capacity, Cached_Statement);
    }
    return d, .{};
} @Opens

// Sets the connection options an ORM program usually wants on a plain Sqlite_Db. `open` leaves SQLite's defaults, in which
// foreign keys are not enforced, and neither this module's `create_table` nor anything else changes a pragma behind
// your back.
configure :: (db: Sqlite_Db, foreign_keys := true, wal := false, busy_milliseconds := 5000) -> Sqlite_Error {
    err := exec(db, ifx foreign_keys then "PRAGMA foreign_keys = ON" else "PRAGMA foreign_keys = OFF");
    if err.kind return err;
    err = busy_timeout(db, busy_milliseconds);
    if err.kind return err;
    if wal {
        err = turn_on_wal(db, busy_milliseconds);
        if err.kind return err;
    }
    return .{};
}

#scope_module

// SQLite doesn't wait for the lock that this takes, whatever the busy timeout is, as it goes from reading to writing in one transaction: see
// sqlite3BtreeSetVersion and sqlite3BtreeBeginTrans in 3.54.1. So of several programs that opened a new file together, some failed at once.
turn_on_wal :: (db: Sqlite_Db, busy_milliseconds: int) -> Sqlite_Error {
    start := current_time_monotonic();
    pause := 1;
    while true {
        err := exec(db, "PRAGMA journal_mode = WAL");
        if err.kind != .BUSY return err;
        waited := to_milliseconds(current_time_monotonic() - start);
        if waited >= busy_milliseconds {
            err.message = tprint("% by another connection for longer than the busy timeout, % ms, while turning on write-ahead logging. Try again, or give more busy_milliseconds", err.message, busy_milliseconds);
            return err;
        }
        sleep_milliseconds(cast(s32) min(pause, cast(int) (busy_milliseconds - waited)));
        pause = min(pause * 2, 25);
    }
    return .{};
}

#scope_export

// Finalizes the cached statements, frees the cache, closes the connection and zeroes it. Safe twice, and on a zero or
// failed value. A copy made earlier must not be used after this.
close :: (d: *Orm_Database) {
    clear_statement_cache(d.*);
    if d.cache {
        push_allocator(d.cache.allocator);
        array_free(d.cache.entries);
        free(d.cache);
        d.cache = null;
    }
    close(*d.db);
    d.* = .{};
}

// Finalizes everything in the cache. Handy before a VACUUM or when you know the statements are finished with.
clear_statement_cache :: (d: Orm_Database) {
    cache := d.cache;
    if !cache return;
    push_allocator(cache.allocator);
    for * cache.entries {
        if it.sql.data {
            close(*it.stmt);
            free(it.sql.data);
            it.* = .{};
        }
    }
    cache.used = 0;
}

#scope_module

// What a generated call works with: the connection, and the cache if it has one.
Orm_Conn :: struct {
    db: Sqlite_Db;
    cache: *Statement_Cache;
}

orm_conn :: (d: Sqlite_Db) -> Orm_Conn { return .{d, null}; }
orm_conn :: (d: Orm_Database) -> Orm_Conn { return .{d.db, d.cache}; }
orm_conn :: (d: *Orm_Database) -> Orm_Conn { return .{d.db, d.cache}; }

orm_db :: (d: Sqlite_Db) -> Sqlite_Db { return d; }
orm_db :: (d: Orm_Database) -> Sqlite_Db { return d.db; }
orm_db :: (d: *Orm_Database) -> Sqlite_Db { return d.db; }

// A statement in use. `from_cache` says it goes back to the cache rather than being finalized.
Orm_Stmt :: struct {
    using #as stmt: Sqlite_Stmt;
    from_cache: bool;
}

// A prepared statement ready to bind: from the cache if there is one and it isn't busy. A busy statement is one a caller
// is still stepping, such as an outer `each` on the same SQL, so it can't be shared and gets a private copy.
orm_prepare :: (conn: Orm_Conn, sql: string) -> Orm_Stmt, Sqlite_Error {
    out: Orm_Stmt;
    cache := conn.cache;
    if !cache {
        s, err := prepare(conn.db, sql);
        out.stmt = s;
        return out, with_sql(err, sql);
    }
    cache.clock += 1;
    free_slot: *Cached_Statement;
    oldest: *Cached_Statement;
    for * cache.entries {
        if !it.sql.data {
            if !free_slot free_slot = it;
            continue;
        }
        if it.sql.count == sql.count && (it.sql.data == sql.data || it.sql == sql) {
            if C.stmt_busy(it.stmt.handle) != 0 {
                cache.prepares += 1;
                s, err := prepare(conn.db, sql);
                out.stmt = s;
                return out, with_sql(err, sql);
            }
            it.last_used = cache.clock;
            cache.hits += 1;
            out.stmt.handle = it.stmt.handle;
            out.from_cache = true;
            return out, .{};
        }
        // Only a finished statement can be evicted, since finalizing a running one would pull it from under its loop.
        if C.stmt_busy(it.stmt.handle) == 0 && (!oldest || it.last_used < oldest.last_used) oldest = it;
    }

    cache.prepares += 1;
    s, err := prepare(conn.db, sql, persistent = true);
    out.stmt = s;
    if err.kind return out, with_sql(err, sql);   // A failed prepare is not cached.

    slot := free_slot;
    if !slot {
        if !oldest return out, .{};               // All busy: this one stays private.
        slot = oldest;
        close(*slot.stmt);
        push_allocator(cache.allocator);
        free(slot.sql.data);
        slot.* = .{};
        cache.evictions += 1;
        cache.used -= 1;
    }
    {
        push_allocator(cache.allocator);
        slot.sql = copy_string(sql);
    }
    slot.stmt = s;
    slot.last_used = cache.clock;
    cache.used += 1;
    out.from_cache = true;
    return out, .{};
}

// Done with a statement. A cached one is rewound and its bindings dropped, because a statement left mid-step blocks
// schema changes and would hold on to memory.
orm_release :: (s: *Orm_Stmt) {
    if !s.handle return;
    if s.from_cache {
        reset(s.stmt);
        clear_bindings(s.stmt);
        s.handle = null;
    } else {
        close(*s.stmt);
    }
}

// Runs a statement that returns no rows to its end.
orm_run :: (s: *Orm_Stmt) -> Sqlite_Error {
    while true {
        has_row, err := step(s.stmt);
        if err.kind return with_sql(err, sql_text(s.stmt));
        if !has_row break;
    }
    return .{};
}
