// Stage 4: migrations against real data, including those that must fail safely.

#import "sqlite";
#import "sqlite/orm";

good_migrations :: () -> [] Orm_Migration {
    LIST :: #run load_migrations("migration_files/good");
    return LIST;
}

make_migration :: (version: int, name: string, sql: string) -> Orm_Migration {
    return .{version, name, sql};
}

two_steps :: () -> [] Orm_Migration {
    out := NewArray(2, Orm_Migration,, temp);
    out[0] = make_migration(1, "0001_a.sql", "create table a(x int); insert into a values (1);");
    out[1] = make_migration(2, "0002_b.sql", "create table b(y int);");
    return out;
}

files_are_embedded_and_sorted :: (t: *Test) {
    good := good_migrations();
    expect_equal(good.count, 3);
    expect_equal(good[0].version, 1);
    expect_equal(good[0].name, "0001_create_notes.sql");
    expect_equal(good[2].version, 10);
    expect(contains(good[1].sql, "ADD COLUMN author"));
} @test

applies_then_nothing_the_second_time :: (t: *Test) {
    db := memory_db(); defer close(*db);
    applied, err := migrate(db, good_migrations());
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 3);
    expect_equal(raw_text(db, "select body from notes"), "seeded");
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('notes') where name = 'author'"), 1);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'notes_author'"), 1);
    expect_equal(raw_text(db, "select group_concat(version) from (select version from orm_migrations order by version)"), "1,2,10");
    expect(raw_int(db, "select applied_at from orm_migrations where version = 1") > 1000000000);

    applied, err = migrate(db, good_migrations());
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 0);
    expect_equal(raw_int(db, "select count(*) from notes"), 1);    // Its INSERT did not run twice.
} @test

survives_closing_a_file_database :: (t: *Test) {
    path := test_file(t, "migrate.db");
    defer remove_test_file(path);
    {
        db := open_sqlite(path); defer close(*db);
        applied := migrate(db, good_migrations());
        expect_equal(applied, 3);
    }
    db := open_sqlite(path); defer close(*db);
    applied, err := migrate(db, good_migrations());
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 0);
} @test

an_edited_file_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    list := two_steps();
    migrate(db, list);
    list[1].sql = "create table b(y int, z int);";
    applied, err := migrate(db, list);
    expect_equal(applied, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(err.message, "migration 0002_b.sql was edited after it ran");
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('b')"), 1);

    states := migration_status(db, list,, temp);
    expect_equal(states[0].status, Orm_Migration_Status.APPLIED);
    expect_equal(states[1].status, Orm_Migration_Status.MODIFIED);

    applied, err = migrate(db, list, allow_modified = true);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 0);
} @test

a_failing_script_leaves_nothing_behind :: (t: *Test) {
    db := memory_db(); defer close(*db);
    list := Orm_Migration.[
        .{1, "0001_good.sql", "create table good(x int);"},
        .{2, "0002_bad.sql", "create table half(x int); insert into half values (1); create table half(x int);"},
        .{3, "0003_never.sql", "create table never(x int);"},
    ];
    applied, err := migrate(db, list);
    expect_equal(applied, 1);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(err.message, "migration 0002_bad.sql: table half already exists");
    expect(!in_transaction(db));
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'good'"), 1);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name in ('half', 'never')"), 0);
    expect_equal(raw_int(db, "select count(*) from orm_migrations"), 1);

    // Fixing the script lets it carry on.
    fixed := list;
    fixed[1].sql = "create table half(x int);";
    applied, err = migrate(db, fixed);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 2);
} @test

statuses_cover_each_case :: (t: *Test) {
    db := memory_db(); defer close(*db);
    list := Orm_Migration.[.{1, "0001.sql", "create table a(x);"}, .{3, "0003.sql", "create table c(x);"}];
    states, err := migration_status(db, list,, temp);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(states[0].status, Orm_Migration_Status.PENDING);
    migrate(db, list);

    // A number below one already run.
    newer := Orm_Migration.[list[0], .{2, "0002.sql", "create table b(x);"}, list[1], .{4, "0004.sql", "create table d(x);"}];
    states = migration_status(db, newer,, temp);
    expect_equal(states[1].status, Orm_Migration_Status.OUT_OF_ORDER);
    expect_equal(states[2].status, Orm_Migration_Status.APPLIED);
    expect_equal(states[3].status, Orm_Migration_Status.PENDING);
    applied, refused := migrate(db, newer);
    expect_equal(applied, 0);
    expect_equal(refused.message, "migration 0002.sql has not run, but a later one has");
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'b'"), 0);
    applied, refused = migrate(db, newer, allow_out_of_order = true);
    expect_equal(refused.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 2);

    // A program older than the database.
    older := Orm_Migration.[list[0]];
    states = migration_status(db, older,, temp);
    missing := 0;
    for states if it.status == .MISSING missing += 1;
    expect_equal(missing, 3);
    _, err2 := migrate(db, older);
    expect(contains(err2.message, "has run on this database, but this program doesn't have it"), err2.message);
} @test

it_refuses_inside_a_transaction :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "BEGIN");
    applied, err := migrate(db, two_steps());
    expect_equal(applied, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    exec(db, "ROLLBACK");
} @test

no_transaction_files_run_as_they_are :: (t: *Test) {
    db := memory_db(); defer close(*db);
    list := Orm_Migration.[.{1, "0001.sql", "-- orm: no-transaction\ncreate table a(x); create table a(x);"}];
    applied, err := migrate(db, list);
    expect_equal(applied, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    // Half done, as its documentation warns, and not recorded.
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'a'"), 1);
    expect_equal(raw_int(db, "select count(*) from orm_migrations"), 0);
} @test

// The trap: rebuilding a parent table with foreign keys in the wrong state cascades away the child rows. These first
// two show the danger through raw SQL, so the third is known to be testing something real.

rebuild_family :: (db: Sqlite_Db) {
    exec(db, #string SQL
        create table parent(id integer primary key, name text not null);
        create table child(id integer primary key, parent integer not null references parent(id) on delete cascade);
        insert into parent values (1, 'p');
        insert into child values (1, 1), (2, 1);
SQL);
}

REBUILD_STEPS :: #string SQL
    create table new_parent(id integer primary key, name text not null, extra int not null default 0);
    insert into new_parent(id, name) select id, name from parent;
    drop table parent;
    alter table new_parent rename to parent;
SQL

a_rebuild_with_foreign_keys_on_loses_children :: (t: *Test) {
    db := memory_db(); defer close(*db);
    rebuild_family(db);
    exec(db, "BEGIN");
    exec(db, REBUILD_STEPS);
    exec(db, "COMMIT");
    expect_equal(raw_int(db, "select count(*) from child"), 0);
} @test

turning_foreign_keys_off_inside_the_transaction_also_loses_them :: (t: *Test) {
    db := memory_db(); defer close(*db);
    rebuild_family(db);
    exec(db, "BEGIN");
    exec(db, "PRAGMA foreign_keys = OFF");    // A no-op inside a transaction.
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);
    exec(db, REBUILD_STEPS);
    exec(db, "COMMIT");
    expect_equal(raw_int(db, "select count(*) from child"), 0);
} @test

a_migration_file_marked_foreign_keys_off_keeps_children :: (t: *Test) {
    db := memory_db(); defer close(*db);
    rebuild_family(db);
    list := Orm_Migration.[.{1, "0001_rebuild.sql", tprint("-- orm: foreign-keys-off\n%", REBUILD_STEPS)}];
    applied, err := migrate(db, list);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 1);
    expect_equal(raw_int(db, "select count(*) from child"), 2);
    expect_equal(raw_int(db, "select extra from parent"), 0);
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);    // Restored.
    // And it still cascades, since the child's reference is intact.
    exec(db, "delete from parent");
    expect_equal(raw_int(db, "select count(*) from child"), 0);
} @test

a_foreign_keys_off_migration_that_breaks_a_key_rolls_back :: (t: *Test) {
    db := memory_db(); defer close(*db);
    rebuild_family(db);
    list := Orm_Migration.[.{1, "0001_bad.sql", "-- orm: foreign-keys-off\ndelete from parent;"}];
    applied, err := migrate(db, list);
    expect_equal(applied, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(contains(err.message, "0001_bad.sql"), err.message);
    expect(contains(err.message, "break a foreign key"), err.message);
    expect_equal(raw_int(db, "select count(*) from parent"), 1);
    expect_equal(raw_int(db, "select count(*) from child"), 2);
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);
    expect_equal(raw_int(db, "select count(*) from orm_migrations"), 0);
} @test

Racer :: struct { path: string; list: [] Orm_Migration; applied: int; error: Sqlite_Error_Kind; message: string; }

#import "Thread";

// It says that it waited, and how long.
a_locked_database_is_reported_with_the_wait :: (t: *Test) {
    path := test_file(t, "locked.db"); defer remove_test_file(path);
    list := Orm_Migration.[.{1, "0001.sql", "create table r(x int);"}];
    holder := open_sqlite(path); defer close(*holder);
    exec(holder, "create table other(x int); begin immediate");
    db := open_database(path, busy_milliseconds = 20); defer close(*db);
    applied, err := migrate(db, list);
    expect_equal(err.kind, Sqlite_Error_Kind.BUSY);
    expect(contains(err.message, "database is locked by another connection for longer than the busy timeout, 20 ms"), err.message);
    exec(holder, "commit");
    applied, err = migrate(db, list);
    expect_equal(applied, 1, err.message);
} @test

// SQLite doesn't wait when it turns on write-ahead logging, so open_database does.
opening_with_wal_waits_for_the_lock :: (t: *Test) {
    path := test_file(t, "wal_wait.db"); defer remove_test_file(path);
    holder := open_sqlite(path); defer close(*holder);
    exec(holder, "create table other(x int); begin immediate");
    early, err := open_database(path, wal = true, busy_milliseconds = 30); defer close(*early);
    expect_equal(err.kind, Sqlite_Error_Kind.BUSY);
    expect(contains(err.message, "for longer than the busy timeout, 30 ms, while turning on write-ahead logging"), err.message);

    thread: Thread;
    release :: (thread: *Thread) -> s64 {
        sleep_milliseconds(150);
        exec((cast(*Sqlite_Db) thread.data).*, "commit");
        return 0;
    }
    thread_init(*thread, release);
    thread.data = *holder;
    thread_start(*thread);
    db, e := open_database(path, wal = true, busy_milliseconds = 60000); defer close(*db);
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
    expect_equal(query_value(db, string, "pragma journal_mode",, temp), "wal");
} @test

// All of them open a new file together.
racing_openers_all_get_wal :: (t: *Test) {
    Opener :: struct { path: string; error: Sqlite_Error_Kind; message: string; }
    open_it :: (thread: *Thread) -> s64 {
        o := cast(*Opener) thread.data;
        db, err := open_database(o.path, wal = true, busy_milliseconds = 60000);
        o.error = err.kind;
        o.message = copy_string(err.message,, temp);
        close(*db);
        return 0;
    }
    path := test_file(t, "openers.db");
    for round: 1..10 {
        defer remove_test_file(path);
        openers: [8] Opener;
        threads: [8] Thread;
        for * openers {
            it.path = path;
            thread_init(*threads[it_index], open_it);
            threads[it_index].data = it;
            thread_start(*threads[it_index]);
        }
        for * threads {
            while !thread_is_done(it) sleep_milliseconds(1);
            thread_deinit(it);
        }
        for openers expect_equal(it.error, Sqlite_Error_Kind.NONE, it.message);
    }
} @test

racing_migrators_each_migration_runs_once :: (t: *Test) {
    path := test_file(t, "race.db");
    defer remove_test_file(path);
    list := Orm_Migration.[
        .{1, "0001.sql", "create table r(x int); insert into r values (1);"},
        .{2, "0002.sql", "insert into r values (2);"},
        .{3, "0003.sql", "insert into r values (3);"},
    ];
    racers: [4] Racer;
    threads: [4] Thread;
    run :: (thread: *Thread) -> s64 {
        racer := cast(*Racer) thread.data;
        db := open_sqlite(racer.path);
        defer close(*db);
        busy_timeout(db, 60000);    // Each commit waits for the disk, and on a busy machine ten seconds were not enough for all four.
        applied, err := migrate(db, racer.list);
        racer.applied = applied;
        racer.error = err.kind;
        racer.message = copy_string(err.message,, temp);
        return 0;
    }
    for * racers {
        it.path = path;
        it.list = list;
        thread_init(*threads[it_index], run);
        threads[it_index].data = it;
        thread_start(*threads[it_index]);
    }
    for * threads {
        while !thread_is_done(it) sleep_milliseconds(1);
        thread_deinit(it);
    }
    total := 0;
    for racers {
        expect_equal(it.error, Sqlite_Error_Kind.NONE, it.message);
        total += it.applied;
    }
    expect_equal(total, 3);
    db := open_sqlite(path); defer close(*db);
    expect_equal(raw_int(db, "select count(*) from r"), 3);
    expect_equal(raw_int(db, "select count(*) from orm_migrations"), 3);
} @test
