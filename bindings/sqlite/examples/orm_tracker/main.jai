// A small issue tracker: a real file, embedded migrations checked against the models while compiling, a seed in a
// transaction, reports through filters, batch loads and checked raw SQL, and a change that fails and rolls back.
//
// It writes tracker.db beside the program, which is gitignored, and removes it at the end. Run from the binding's folder:
//   jaic examples/orm_tracker/main.jai -import_dir .. -exe examples/orm_tracker/tracker.bin && ./examples/orm_tracker/tracker.bin
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "System";
#import "sqlite";
#import "sqlite/orm";

Status :: enum u8 { OPEN; IN_PROGRESS; DONE; }
Priority :: enum u8 { LOW; NORMAL; URGENT; }

Project :: struct @table(projects) {
    id:   s64;    @primary_key
    name: string; @unique
}

Person :: struct @table(people) {
    id:   s64;    @primary_key
    name: string;
}

Issue :: struct @table(issues) {
    id:       s64;                  @primary_key
    project:  Orm_Id(Project);          @index @on_delete(cascade)
    title:    string;
    status:   Status;               @as_text
    assignee: Orm_Nullable(Orm_Id(Person)); @on_delete(set_null)
    opened:   s64;                  @db_default(unixepoch())
    priority: Priority = .NORMAL;   @default(1)
}

Comment :: struct @table(comments) {
    id:     s64;        @primary_key
    issue:  Orm_Id(Issue);  @index @on_delete(cascade)
    author: Orm_Id(Person);
    body:   string;
}

// A cheap read of just what a list needs.
Issue_Line :: Orm_Partial(Issue, "id, title, priority");

SCHEMA :: Type.[Project, Person, Issue, Comment];
MIGRATIONS :: #run load_migrations("migrations");

// A migration that doesn't produce these models won't compile, and neither will a query that doesn't fit them.
#run check_migrations(SCHEMA, MIGRATIONS);
checked :: #bake_arguments fetch_checked(schema = SCHEMA);

fail_on :: (err: Sqlite_Error, what: string, loc := #caller_location) {
    if !err.kind return;
    print("% failed: %\n", what, err.message);
    exit(1);
}

seed :: (db: Orm_Database) -> Sqlite_Error {
    err: Sqlite_Error;
    for transaction(db, *err) {
        engine:, err = insert_id(db, Project.{name = "Engine"});
        if err.kind break;
        docs:, err = insert_id(db, Project.{name = "Docs"});
        if err.kind break;
        ada:, err = insert_id(db, Person.{name = "Ada"});
        if err.kind break;
        grace:, err = insert_id(db, Person.{name = "Grace"});
        if err.kind break;
        linus:, err = insert_id(db, Person.{name = "Linus"});
        if err.kind break;

        issues := Issue.[
            .{project = engine, title = "Valves stick when cold", priority = .URGENT, assignee = some(ada), status = .IN_PROGRESS},
            .{project = engine, title = "Gauge reads high", assignee = some(grace)},
            .{project = engine, title = "Rattle at idle", priority = .LOW},
            .{project = docs, title = "Write the manual", assignee = some(ada), status = .DONE},
            .{project = docs, title = "Fix the index", priority = .LOW, assignee = some(linus)},
        ];
        err = insert_many(db, issues);
        if err.kind break;

        comments := Comment.[
            .{issue = .{1}, author = grace, body = "Happens below 5 degrees."},
            .{issue = .{1}, author = ada, body = "Found it: the spring."},
            .{issue = .{4}, author = linus, body = "Shipped."},
        ];
        err = insert_many(db, comments);
        if err.kind break;
    }
    return err;
}

show_open_work :: (db: Orm_Database) -> Sqlite_Error {
    print("\nOpen work, most urgent first:\n");
    issues, err := select(db, Issue, #code it.status != .DONE, order_by = #code .[desc(it.priority), it.id]);
    if err.kind return err;
    defer free_rows(issues);

    // One statement for each relation, however many issues there are.
    people: Loaded_One(Person);
    comments: Loaded_Many(Comment);
    statements := count_statements(db, #code {
        people, err = load_one(db, issues, Person);
        if !err.kind comments, err = load_many(db, issues, Comment);
    });
    defer free_loaded(*people);
    defer free_loaded(*comments);
    if err.kind return err;

    for issues {
        who := ifx people.of[it_index] then people.of[it_index].name else "nobody";
        print("  [%] #% % (%, % comments)\n", it.priority, it.id, it.title, who, comments.groups[it_index].count);
    }
    print("  (% statements for both relations)\n", statements);
    return .{};
}

// Moves an issue on, and closes it with a comment: both or neither.
close_issue :: (db: Orm_Database, issue: Orm_Id(Issue), author: Orm_Id(Person), note: string) -> Sqlite_Error {
    err: Sqlite_Error;
    for transaction(db, *err, mode = .IMMEDIATE) {
        n:, err = update_where(db, Issue, #code it.status = .DONE, #code it.id == issue);
        if err.kind break;
        if n != 1 {
            err.kind = .NOTFOUND;
            err.message = tprint("there is no issue %", issue.value);
            break;
        }
        _, err = insert_id(db, Comment.{issue = issue, author = author, body = note});
        if err.kind break;
    }
    return err;
}

report_by_person :: (db: Orm_Database) -> Sqlite_Error {
    Row :: struct { name: string; open: int; urgent: int; }
    rows, err := checked(db, Row, #string SQL
        select p.name,
               count(*) filter (where i.status <> 'DONE') as open,
               count(*) filter (where i.status <> 'DONE' and i.priority = 2) as urgent
        from people p join issues i on i.assignee = p.id
        group by p.id order by open desc, p.name
    SQL);
    if err.kind return err;
    defer free_rows(rows);
    print("\nBy person:\n");
    for rows print("  %: % open, % urgent\n", it.name, it.open, it.urgent);
    return .{};
}

main :: () {
    folder := path_strip_filename(get_path_of_running_executable());
    path := tprint("%tracker.db", folder);
    defer for string.["", "-wal", "-shm"] {
        file := tprint("%1%2", path, it);
        if file_exists(file) file_delete(file);
    }
    if file_exists(path) file_delete(path);

    // Migrate, close, and open again: nothing left to do the second time.
    {
        db, err := open_database(path, wal = true);
        fail_on(err, "open");
        defer close(*db);
        applied:, err = migrate(db, MIGRATIONS);
        fail_on(err, "migrate");
        print("% migrations applied\n", applied);
    }
    db, err := open_database(path, wal = true);
    fail_on(err, "open");
    defer close(*db);
    applied:, err = migrate(db, MIGRATIONS);
    fail_on(err, "migrate");
    print("% migrations applied on the second run\n", applied);

    // The database matches the models, or we'd rather know now.
    fail_on(check_schema(db, SCHEMA), "schema check");

    fail_on(seed(db), "seed");
    print("% issues in % projects\n", count(db, Issue), count(db, Project));

    fail_on(show_open_work(db), "listing");

    // A projection reads only what it names.
    lines, err2 := select(db, Issue_Line, #code like(it.title, "%the%"), order_by = #code it.id);
    fail_on(err2, "search");
    defer free_rows(lines);
    print("\nTitles with \"the\":\n");
    for lines print("  #% %\n", it.id, it.title);

    ada, found := find_where(db, Person, #code it.name == "Ada");
    defer free_row(*ada);
    assert(found);
    fail_on(close_issue(db, .{1}, id_of(ada), "Fixed the spring."), "closing");
    print("\nClosed #1. Comments on it: %\n", count(db, Comment, #code it.issue.value == 1));

    // This one fails halfway, because there is no issue 99, and leaves no trace.
    before := count(db, Comment);
    failure := close_issue(db, .{99}, id_of(ada), "Never recorded.");
    print("Closing #99: %. Comments before % and after %\n", failure.message, before, count(db, Comment));

    fail_on(report_by_person(db), "report");

    // Dropping a project takes its issues and their comments, by the foreign keys in the schema.
    n, err3 := delete_where(db, Project, #code it.name == "Docs");
    fail_on(err3, "delete");
    print("\nDeleted % project. Issues left: %. Comments left: %\n", n, count(db, Issue), count(db, Comment));

    print("\nStatements compiled: %. Reused: %.\n", db.cache.prepares, db.cache.hits);
}
