// Checking raw SQL while compiling, against a real SQLite and the DDL of your models. `#run` can't call the static
// archive the program links, so this loads a shared build of the same library with dlopen, which leaves the final
// program with no dependency on it. It only ever adds confidence: when the library isn't there, or this is a cross
// build, the checks are skipped with a one-line note and the build carries on.
//
// The library is the shared build beside the archive, where there is one (see tools/make_shared.jai). Otherwise it's made
// on demand from the committed archive with `cc`, into a `.build` folder beside this module, the first time a check needs
// it. To change that policy, see the module parameters in module.jai.

#scope_export

// `fetch`, with its SQL checked while compiling: syntax, tables and columns against `schema`, the number of arguments,
// each result column against a member of `T`, and each member against a result column. A mistake is a compile error on
// this line. A program usually bakes its schema once:
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// SCHEMA :: Type.[User];
// checked :: #bake_arguments fetch_checked(schema = SCHEMA);
// Row :: struct { email: string; n: int; }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     insert_id(db, User.{email = "a@x", age = 40});
//     rows, err := checked(db, Row, "select email, age as n from users where age > ?", 1);
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows[0].n == 40);
// }
// ```
//
// `migrations` checks the SQL against the tables, views, triggers and full-text tables that they make, instead of the
// models' tables, and `functions` names the SQL functions that the program registers: see [Orm_Function].
fetch_checked :: (db: $D, $schema: [] Type, $T: Type, $sql: string, args: ..Any, $allow_extra := false, $migrations: [] Orm_Migration = .[], $functions: [] Orm_Function = .[], $call := #caller_code) -> [] T, Sqlite_Error
#modify { ok, message := fetch_modify(T, D); return ok, message; }
#expand {
    #run check_query(schema, T, sql, allow_extra, call, migrations = migrations, functions = functions);
    rows, err := fetch(db, T, sql, ..args, allow_extra = allow_extra);
    return rows, err;
}

// Checks a statement while compiling, for SQL you run some other way: `#run check_sql(SCHEMA, "delete from users");`.
// `migrations` and `functions` as for [fetch_checked].
check_sql :: (schema: [] Type, sql: string, migrations: [] Orm_Migration = .[], functions: [] Orm_Function = .[], loc := #caller_location) {
    problem, _ := compile_time_problem(schema, sql, null, false, -1, loc, migrations = migrations, functions = functions);
    if problem compiler_report(problem, loc);
}

// Replays migrations on an empty database while compiling, and reports where the result differs from the models, so a
// model and its migrations can't drift apart unnoticed. It compares columns, keys, foreign keys, unique constraints and indexes. An
// index that a model can't declare, with a WHERE or on an expression, may be in the migrations alone.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// MIGRATIONS :: Orm_Migration.[
//     .{1, "0001_users.sql", "CREATE TABLE users (id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, age INTEGER NOT NULL) STRICT;"},
// ];
// #run check_migrations(Type.[User], MIGRATIONS);
// main :: () { }
// ```
//
// `functions` names the SQL functions that the migrations use, in an index or a view: see [Orm_Function].
check_migrations :: (schema: [] Type, migrations: [] Orm_Migration, functions: [] Orm_Function = .[], loc := #caller_location) {
    problem := migrations_problem(schema, migrations, functions, loc);
    if problem compiler_report(problem, loc);
}

// An SQL function that the program registers with `create_function`, for SQL checked while compiling: its name, and
// how many arguments it takes, or -1 for any number. The check registers a stand-in of that name, which gives NULL if
// it's called while migrations are replayed, and believes the list: a function that the program doesn't register at
// run time still fails there. Aggregates and collations of your own aren't in it.
//
// ```jai
// #import "Basic";
// #import "String";
// #import "sqlite";
// #import "sqlite/orm";
//
// Entry :: struct @table(history) {
//     id:      s64;    @primary_key
//     command: string;
// }
//
// SCHEMA    :: Type.[Entry];
// FUNCTIONS :: Orm_Function.[.{"regexp", 2}];    // `x regexp y` is regexp(y, x).
// checked   :: #bake_arguments fetch_checked(schema = SCHEMA, functions = FUNCTIONS);
// Row :: struct { id: s64; }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     create_function(db, "regexp", (pattern: string, text: string) -> bool { return begins_with(text, pattern); }, deterministic = true);
//     insert_id(db, Entry.{command = "git status"});
//     rows, err := checked(db, Row, "select id from history where command regexp ?", "git");
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows.count == 1);
// }
// ```
Orm_Function :: struct {
    name: string;
    arguments: int;    // -1: any number.
}

#scope_module

// The library has to be one for the system the compiler runs on. Without cross-compiling, which is refused here, that's
// the system the program is for, so OS and CPU name it.
#if (OS == .LINUX || OS == .MACOS) && !IS_CROSS_COMPILING {
    Dl :: #import "POSIX";
    CAN_LOAD_LIBRARY :: true;
} else {
    CAN_LOAD_LIBRARY :: false;
}

Ct_Open     :: #type (path: *u8, db: **void) -> s32 #c_call;
Ct_Close    :: #type (db: *void) -> s32 #c_call;
Ct_Exec     :: #type (db: *void, sql: *u8, callback: *void, argument: *void, error: **u8) -> s32 #c_call;
Ct_Prepare  :: #type (db: *void, sql: *u8, count: s32, statement: **void, tail: **u8) -> s32 #c_call;
Ct_Finalize :: #type (statement: *void) -> s32 #c_call;
Ct_Step     :: #type (statement: *void) -> s32 #c_call;
Ct_Errmsg   :: #type (db: *void) -> *u8 #c_call;
Ct_Int      :: #type (statement: *void) -> s32 #c_call;
Ct_Name     :: #type (statement: *void, index: s32) -> *u8 #c_call;
Ct_Auto     :: #type (entry: *void) -> s32 #c_call;
Ct_Function :: #type (db: *void, name: *u8, arguments: s32, flags: s32, data: *void, call: *void, step: *void, final: *void, destroy: *void) -> s32 #c_call;

Compile_Time_Sqlite :: struct {
    tried: bool;
    loaded: bool;
    open_: Ct_Open;
    close_: Ct_Close;
    exec_: Ct_Exec;
    prepare_: Ct_Prepare;
    finalize_: Ct_Finalize;
    step_: Ct_Step;
    errmsg_: Ct_Errmsg;
    column_count_: Ct_Int;
    column_name_: Ct_Name;
    column_decltype_: Ct_Name;
    column_text_: Ct_Name;
    parameter_count_: Ct_Int;
    create_function_: Ct_Function;
    result_null: *void;      // sqlite3_result_null, the stand-in for a function of the program's: see register_functions.
    has_vec1: bool;          // vec1 is in the library, and registered with every connection it opens.
}

compile_time_sqlite: Compile_Time_Sqlite;
compile_time_note_given := false;
vector_note_given := false;

// One connection per distinct set of tables, kept across the whole compile: one per schema's DDL, or per list of
// migrations, and per list of functions.
Compile_Time_Connection :: struct {
    ddl: string;                      // Without migrations.
    migrations: [] Orm_Migration;     // With them.
    functions: [] Orm_Function;
    db: *void;
    problem: string;
    without_statements: [] string;    // The migrations that hold no SQL, whose code, if any, isn't run here.
}
compile_time_connections: [..] Compile_Time_Connection;

skip_note :: (reason: string, loc: Source_Code_Location) {
    if compile_time_note_given return;
    compile_time_note_given = true;
    compiler_report(tprint("sqlite/orm: SQL is not being checked while compiling, since %", reason), loc, mode = .WARNING);
}

// "vec1" in the name, so that one built before vec1 joined the archive isn't reused.
library_file_name :: () -> string {
    extension := ifx OS == .MACOS then "dylib" else "so";
    return tprint("libsqlite3_check_%_vec1.%", C.VERSION, extension);
}

// A schema with @vector members needs vec1 in the compile-time SQLite. Without it, its SQL is skipped, with a note,
// rather than failing on tables that do exist when the program runs.
vectors_unavailable :: (schema: [] Type, loc: Source_Code_Location) -> bool {
    if compile_time_sqlite.has_vec1 return false;
    for schema if has_vectors(it) {
        if !vector_note_given {
            vector_note_given = true;
            compiler_report("sqlite/orm: SQL for models with @vector members is not being checked while compiling, since the compile-time SQLite has no vec1. Rebuild it with tools/make_shared.jai, or delete .build", loc, mode = .WARNING);
        }
        return true;
    }
    return false;
}

// The shared build beside the host's archive, if there is one: what `#run` on the sqlite module itself would call.
shared_library :: () -> string {
    archive := host_archive();
    if !archive return "";
    path := tprint("%.so", slice(archive, 0, archive.count - 2));
    return ifx file_exists(path) then path else "";
}

host_archive :: () -> string {
    #if OS == .LINUX && CPU == .X64        return tprint("%../lib/linux-x64/libsqlite3.a", #filepath);
    else #if OS == .LINUX && CPU == .ARM64 return tprint("%../lib/linux-arm64/libsqlite3.a", #filepath);
    else #if OS == .MACOS && CPU == .ARM64 return tprint("%../lib/macos-arm64/libsqlite3.a", #filepath);
    else #if OS == .MACOS && CPU == .X64   return tprint("%../lib/macos-x64/libsqlite3.a", #filepath);
    else return "";
}

// A quote-safe path for a shell command.
shell_quoted :: (text: string) -> string {
    return tprint("'%'", replace(text, "'", "'\\''",, temp));
}

// Builds the library with the C compiler that linking needs anyway. Through libc's `system`, since it doesn't run any
// Jai in the child process, which `run_command` does and which doesn't work while compiling. A temporary name and a
// rename keep two compilers running at once from loading a half-written file.
build_check_library :: (path: string, folder: string) -> bool {
    #if CAN_LOAD_LIBRARY {
        System :: #type (command: *u8) -> s32 #c_call;
        self := Dl.dlopen(null, Dl.RTLD_NOW);
        run := cast(System) Dl.dlsym(self, "system");
        if !run return false;
        archive := host_archive();
        if !archive || !file_exists(archive) return false;
        make_directory_if_it_does_not_exist(folder);
        temporary := tprint("%.%.tmp", path, cast(int) Dl.getpid());
        link := ifx OS == .MACOS
            then tprint("cc -dynamiclib -o % -Wl,-force_load,%", shell_quoted(temporary), shell_quoted(archive))
            else tprint("cc -shared -o % -Wl,--whole-archive % -Wl,--no-whole-archive -lm -lpthread", shell_quoted(temporary), shell_quoted(archive));
        command := tprint("% 2>/dev/null && mv % %", link, shell_quoted(temporary), shell_quoted(path));
        return run(temp_c_string(command)) == 0 && file_exists(path);
    } else {
        return false;
    }
}

// Loads the library, once per compile. False, with a reason, if it can't.
load_check_library :: () -> bool, reason: string {
    sqlite := *compile_time_sqlite;
    if sqlite.tried return sqlite.loaded, "the compile-time library could not be loaded";
    sqlite.tried = true;

    #if CAN_LOAD_LIBRARY {
        folder := tprint("%../.build", #filepath);
        path := ifx CHECK_LIBRARY then CHECK_LIBRARY else shared_library();
        if !path path = tprint("%/%", folder, library_file_name());
        if !file_exists(path) {
            if !BUILD_CHECK_LIBRARY return false, tprint("% does not exist and BUILD_CHECK_LIBRARY is off", path);
            if !build_check_library(path, folder) return false, "`cc` could not build the compile-time library";
        }
        lib := Dl.dlopen(temp_c_string(path), Dl.RTLD_NOW);
        if !lib && !CHECK_LIBRARY && path == shared_library() {
            // The shared build shipped beside the archive won't load here, most likely for needing a newer glibc. One
            // built on this machine will.
            reason := "perhaps it needs a newer glibc";
            path = tprint("%/%", folder, library_file_name());
            if !file_exists(path) {
                if !BUILD_CHECK_LIBRARY return false, tprint("% could not be loaded (%), and BUILD_CHECK_LIBRARY is off", shared_library(), reason);
                if !build_check_library(path, folder) return false, tprint("% could not be loaded (%), and `cc` could not build another", shared_library(), reason);
            }
            lib = Dl.dlopen(temp_c_string(path), Dl.RTLD_NOW);
        }
        if !lib return false, tprint("% could not be loaded", path);

        symbol :: (lib: *void, name: string) -> *void { return Dl.dlsym(lib, temp_c_string(name)); }
        sqlite.open_ = cast(Ct_Open) symbol(lib, "sqlite3_open");
        sqlite.close_ = cast(Ct_Close) symbol(lib, "sqlite3_close");
        sqlite.exec_ = cast(Ct_Exec) symbol(lib, "sqlite3_exec");
        sqlite.prepare_ = cast(Ct_Prepare) symbol(lib, "sqlite3_prepare_v2");
        sqlite.finalize_ = cast(Ct_Finalize) symbol(lib, "sqlite3_finalize");
        sqlite.step_ = cast(Ct_Step) symbol(lib, "sqlite3_step");
        sqlite.errmsg_ = cast(Ct_Errmsg) symbol(lib, "sqlite3_errmsg");
        sqlite.column_count_ = cast(Ct_Int) symbol(lib, "sqlite3_column_count");
        sqlite.column_name_ = cast(Ct_Name) symbol(lib, "sqlite3_column_name");
        sqlite.column_decltype_ = cast(Ct_Name) symbol(lib, "sqlite3_column_decltype");
        sqlite.column_text_ = cast(Ct_Name) symbol(lib, "sqlite3_column_text");
        sqlite.parameter_count_ = cast(Ct_Int) symbol(lib, "sqlite3_bind_parameter_count");
        sqlite.create_function_ = cast(Ct_Function) symbol(lib, "sqlite3_create_function_v2");
        sqlite.result_null = symbol(lib, "sqlite3_result_null");
        if !sqlite.open_ || !sqlite.prepare_ || !sqlite.parameter_count_ {
            missing := ifx !sqlite.open_ then "sqlite3_open" else ifx !sqlite.prepare_ then "sqlite3_prepare_v2" else "sqlite3_bind_parameter_count";
            why := Dl.dlerror();
            return false, tprint("% has no % (%)", path, missing, ifx why then to_string(why) else "and nothing says why");
        }
        // vec1 is in the same archive. Registering it is C calling C, so it works while compiling.
        vec1_init := symbol(lib, "sqlite3_vec1_init");
        auto_extension := cast(Ct_Auto) symbol(lib, "sqlite3_auto_extension");
        if vec1_init && auto_extension sqlite.has_vec1 = auto_extension(vec1_init) == 0;
        sqlite.loaded = true;
        return true, "";
    } else {
        if IS_CROSS_COMPILING return false, "this is a cross build";
        return false, "this host has no compile-time library yet";
    }
}

c_string_to_text :: (p: *u8) -> string {
    if !p return "";
    return to_string(p);
}

// The SQL of a schema, worked out once: each checked call asks for it, and for 200 models that's most of what the check takes.
kept_schema_sql :: (schema: [] Type) -> string {
    for known: compile_time_schemas {
        if known.types.count != schema.count continue;
        same := true;
        for schema if it != known.types[it_index] { same = false; break; }
        if same return known.sql;
    }
    push_allocator(context.default_allocator);    // Kept: see columns_for_checks.
    entry: Compile_Time_Schema;
    entry.types = array_copy(schema);
    entry.sql = schema_sql(schema);
    array_add(*compile_time_schemas, entry);
    return entry.sql;
}

Compile_Time_Schema :: struct { types: [] Type; sql: string; }
compile_time_schemas: [..] Compile_Time_Schema;

// The DDL of a schema in a connection of its own. "" and no problem means a new one; a broken schema is a problem.
schema_connection :: (ddl: string, functions: [] Orm_Function = .[]) -> db: *void, problem: string {
    for compile_time_connections if !it.migrations.count && it.ddl == ddl && same_functions(it.functions, functions) return it.db, it.problem;
    push_allocator(context.default_allocator);    // Kept: see columns_for_checks.
    sqlite := *compile_time_sqlite;
    entry: Compile_Time_Connection;
    entry.ddl = copy_string(ddl);
    entry.functions = kept_functions(functions);
    name := ":memory:";
    sqlite.open_(temp_c_string(name), *entry.db);
    entry.problem = register_functions(entry.db, functions);
    if !entry.problem && sqlite.exec_(entry.db, temp_c_string(ddl), null, null, null) != 0 {
        entry.problem = sprint("the schema's own DDL fails: %", c_string_to_text(sqlite.errmsg_(entry.db)));
    }
    array_add(*compile_time_connections, entry);
    return entry.db, entry.problem;
}

// The migrations replayed on an empty database, in a connection of their own, as `migrate` runs them but for their code.
// A migration that fails is a problem, and so is one that `migrate` would refuse.
migrations_connection :: (migrations: [] Orm_Migration, functions: [] Orm_Function) -> db: *void, problem: string, without_statements: [] string {
    for compile_time_connections {
        if it.migrations.count == migrations.count && same_migrations(it.migrations, migrations) && same_functions(it.functions, functions) {
            return it.db, it.problem, it.without_statements;
        }
    }
    push_allocator(context.default_allocator);    // Kept: see columns_for_checks.
    sqlite := *compile_time_sqlite;
    entry: Compile_Time_Connection;
    entry.migrations = NewArray(migrations.count, Orm_Migration);
    for migrations entry.migrations[it_index] = .{version = it.version, name = copy_string(it.name), sql = copy_string(it.sql)};
    entry.functions = kept_functions(functions);
    name := ":memory:";
    sqlite.open_(temp_c_string(name), *entry.db);
    entry.problem = register_functions(entry.db, functions);
    if !entry.problem && !run_text(entry.db, LEDGER_SQL) entry.problem = sprint("the ledger of migrations can't be made: %", last_error(entry.db));
    without: [..] string;
    if !entry.problem for entry.migrations {
        problem, statements := replay_migration(entry.db, it);
        if problem {
            entry.problem = sprint("migration %, replayed for this check: %", it.name, problem);
            break;
        }
        if !statements array_add(*without, it.name);
    }
    entry.without_statements = without;
    array_add(*compile_time_connections, entry);
    return entry.db, entry.problem, entry.without_statements;
}

// Runs one migration's SQL a statement at a time, in a transaction unless it says `-- orm: no-transaction`. Its code
// isn't run: only the program has it. "" and how many statements it held, or what failed.
replay_migration :: (db: *void, migration: Orm_Migration) -> problem: string, statements: int {
    sqlite := *compile_time_sqlite;
    options, refused := migration_options(migration.sql);
    if refused return sprint("migrate refuses it: %", refused), 0;
    in_transaction := !options.no_transaction;
    if in_transaction && !run_text(db, "BEGIN") return last_error(db), 0;
    text := temp_c_string(migration.sql);
    done := 0;    // Bytes of the text run so far.
    statements := 0;
    while done < migration.sql.count {
        statement: *void;
        tail: *u8;
        problem: string;
        if sqlite.prepare_(db, text + done, cast(s32) (migration.sql.count - done), *statement, *tail) != 0 {
            problem = last_error(db);
        } else if statement {
            statements += 1;
            result := sqlite.step_(statement);
            while result == C.ROW result = sqlite.step_(statement);
            if result != C.DONE problem = last_error(db);
            sqlite.finalize_(statement);
        }
        if problem {
            if in_transaction run_text(db, "ROLLBACK");
            return problem, statements;
        }
        if !statement break;    // Only comments or spaces were left.
        next := ifx tail then migration.sql.count - c_style_strlen(tail) else migration.sql.count;    // SQLite stops at a zero byte, as when the program runs.
        if next <= done break;
        done = next;
    }
    if in_transaction && !run_text(db, "COMMIT") return last_error(db), statements;
    return "", statements;
}

run_text :: (db: *void, sql: string) -> bool {
    return compile_time_sqlite.exec_(db, temp_c_string(sql), null, null, null) == 0;
}

last_error :: (db: *void) -> string {
    return copy_string(c_string_to_text(compile_time_sqlite.errmsg_(db)));
}

same_migrations :: (a: [] Orm_Migration, b: [] Orm_Migration) -> bool {
    if a.count != b.count return false;
    for a if it.version != b[it_index].version || it.name != b[it_index].name || it.sql != b[it_index].sql return false;
    return true;
}

same_functions :: (a: [] Orm_Function, b: [] Orm_Function) -> bool {
    if a.count != b.count return false;
    for a if it.name != b[it_index].name || it.arguments != b[it_index].arguments return false;
    return true;
}

// A copy in the current allocator, which is the default one where it's kept.
kept_functions :: (functions: [] Orm_Function) -> [] Orm_Function {
    if !functions.count return .[];
    out := NewArray(functions.count, Orm_Function);
    for functions out[it_index] = .{name = copy_string(it.name), arguments = it.arguments};
    return out;
}

// Registers each function of the list with a stand-in, so that SQL naming it prepares, and one with the wrong number of
// arguments doesn't. The stand-in is SQLite's own sqlite3_result_null, so that no compile-time code is called back from
// C: it's called with (context, count, values), of which it reads the first, which every C ABI that the check runs on
// allows. It's deterministic, so that an index may use it: whether the real one is, is for `create_function` to say.
register_functions :: (db: *void, functions: [] Orm_Function) -> problem: string {
    if !functions.count return "";
    sqlite := *compile_time_sqlite;
    if !sqlite.create_function_ || !sqlite.result_null return "the compile-time SQLite has no sqlite3_create_function_v2, so the functions can't be checked";
    for functions {
        if !it.name return "a function in the list has no name";
        if it.arguments < -1 return sprint("the function % takes % arguments in the list: -1 means any number", it.name, it.arguments);
        if sqlite.create_function_(db, temp_c_string(it.name), cast(s32) min(it.arguments, 1 << 20), C.UTF8 | C.DETERMINISTIC, null, sqlite.result_null, null, null, null) != 0 {
            return sprint("the function % with % arguments can't be registered: %", it.name, it.arguments, last_error(db));
        }
    }
    return "";
}

// What's wrong with this SQL, or "". The second result is true if the check ran at all.
compile_time_problem :: (schema: [] Type, sql: string, row: *Type_Info_Struct, allow_extra: bool, argument_count: int, loc := #caller_location, migrations: [] Orm_Migration = .[], functions: [] Orm_Function = .[]) -> problem: string, checked: bool {
    loaded, reason := load_check_library();
    if !loaded {
        skip_note(reason, #location());
        return "", false;
    }
    if vectors_unavailable(schema, loc) return "", false;
    db: *void;
    without_statements: [] string;
    if migrations.count {
        replay_problem: string;
        db, replay_problem, without_statements = migrations_connection(migrations, functions);
        if replay_problem {
            if !compile_time_sqlite.has_vec1 && contains(replay_problem, "no such module: vec1") {
                if !vector_note_given {
                    vector_note_given = true;
                    compiler_report("sqlite/orm: SQL checked against migrations that make vec1 tables is not being checked while compiling, since the compile-time SQLite has no vec1. Rebuild it with tools/make_shared.jai, or delete .build", loc, mode = .WARNING);
                }
                return "", false;
            }
            return replay_problem, true;
        }
    } else {
        ddl := kept_schema_sql(schema);
        schema_problem: string;
        db, schema_problem = schema_connection(ddl, functions);
        if schema_problem return schema_problem, true;
    }
    problem := sql_problem(db, sql, row, allow_extra, argument_count);
    if problem.tables_could_differ && without_statements.count {
        // What a migration's code made isn't there. A file without SQL is the only sign that it has some.
        names := join(..without_statements, ", ",, temp);
        which := ifx without_statements.count == 1 then tprint("migration % holds", names) else tprint("migrations % hold", names);
        return tprint("%. (% no SQL: what code run with it makes isn't there while compiling, and such SQL has to go through fetch)", problem.text, which), true;
    }
    return problem.text, true;
}

Sql_Problem :: struct {
    text: string;
    tables_could_differ: bool;    // A table, column or function that's missing, or a table of another shape.
}

// What's wrong with this SQL on this connection.
sql_problem :: (db: *void, sql: string, row: *Type_Info_Struct, allow_extra: bool, argument_count: int) -> Sql_Problem {
    sqlite := *compile_time_sqlite;
    statement: *void;
    tail: *u8;
    text := temp_c_string(sql);
    if sqlite.prepare_(db, text, cast(s32) sql.count, *statement, *tail) != 0 {
        message := copy_string(c_string_to_text(sqlite.errmsg_(db)));
        return .{message, begins_with(message, "no such ")};
    }
    if !statement return .{"this SQL holds no statement", false};
    defer sqlite.finalize_(statement);

    if tail && tail.* != 0 {
        rest := trim(to_string(tail));
        if rest return .{"fetch takes one SQL statement, and this has more", false};
    }

    if argument_count >= 0 {
        wanted := sqlite.parameter_count_(statement);
        if wanted != argument_count return .{tprint("this SQL takes % parameter%, and the call passes %", wanted, ifx wanted == 1 then "" else "s", argument_count), false};
    }
    if !row return .{};

    columns := fetch_columns(row);
    count := sqlite.column_count_(statement);
    seen := NewArray(columns.count, bool,, temp);
    for i: 0..count - 1 {
        name := c_string_to_text(sqlite.column_name_(statement, i));
        member := -1;
        for columns if equal_ignoring_case(it.name, name) member = it_index;
        if member < 0 {
            if allow_extra continue;
            return .{tprint("the result column '%' has no member in %", name, row.name), true};
        }
        seen[member] = true;
        declared := c_string_to_text(sqlite.column_decltype_(statement, i));
        if declared && !storage_matches(columns[member], declared) {
            return .{tprint("the result column '%' is declared %, and %.% is stored as %", name, declared, row.name, columns[member].member, columns[member].sql_type), true};
        }
    }
    for columns {
        if !seen[it_index] return .{tprint("%.% has no result column, which would need to be named '%'", row.name, it.member, it.name), true};
    }
    return .{};
}

// Only columns read straight from a table have a declared type. Expressions don't, so they aren't checked: guessing is
// worse than saying nothing.
storage_matches :: (column: Model_Column, declared: string) -> bool {
    upper := to_upper_copy(declared,, temp);
    if upper == column.sql_type return true;
    // A `real` member can read an integer column, and text and blobs convert.
    if column.sql_type == "REAL" && upper == "INTEGER" return true;
    if (column.sql_type == "TEXT" && upper == "BLOB") || (column.sql_type == "BLOB" && upper == "TEXT") return true;
    // Anything else is a type SQLite's affinity rules let through, in a table that isn't STRICT.
    return upper != "INTEGER" && upper != "REAL" && upper != "TEXT" && upper != "BLOB";
}

// How many arguments a call of [fetch_checked] passes for the SQL, or -1 if that can't be told from its syntax, where a spread is one
// argument and a constant only a name. `fetch` then counts them when it runs.
arguments_after_sql :: (call: Code, sql: string, T: Type) -> int {
    root := compiler_get_nodes(call);
    if !root || root.kind != .PROCEDURE_CALL return -1;
    unnamed: [..] *Code_Node;
    has_db, has_schema, has_sql := false;    // By name.
    for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if it.expression.node_flags & .EXPRESSION_IS_SPREAD return -1;
        if !it.name {
            array_add(*unnamed, it.expression);
            continue;
        }
        name := it.name.name;
        if name == "T" || name == "args" return -1;
        if name == "db"     has_db = true;
        if name == "schema" has_schema = true;
        if name == "sql"    has_sql = true;
    }
    for unnamed {
        if it.kind == .LITERAL && (cast(*Code_Literal) it).value_type == .STRING && (cast(*Code_Literal) it)._string == sql return unnamed.count - it_index - 1;
    }
    // Otherwise by the row's type, which comes before the SQL. The schema isn't there if it was baked.
    first := ifx has_db then 0 else 1;
    last := ifx has_schema then first else first + 1;
    for i: first..last {
        if i >= unnamed.count || last_name(expression_text(unnamed[i])) != last_name(tprint("%", T)) continue;
        after := unnamed.count - i - 1;
        return ifx has_sql then after else after - 1;
    }
    return -1;
}

// `Row` from `Models.Row`.
last_name :: (path: string) -> string {
    at := find_index_from_right(path, #char ".");
    return slice(path, at + 1, path.count - at - 1);
}

check_query :: (schema: [] Type, T: Type, sql: string, allow_extra: bool, call: Code, count_arguments := true, migrations: [] Orm_Migration = .[], functions: [] Orm_Function = .[]) {
    loc := make_location(compiler_get_nodes(call));
    loaded, reason := load_check_library();
    if !loaded {
        skip_note(reason, loc);
        return;
    }
    problem := compile_time_problem(schema, sql, cast(*Type_Info_Struct) T, allow_extra, ifx count_arguments then arguments_after_sql(call, sql, T) else -1, loc, migrations = migrations, functions = functions);
    if problem compiler_report(problem, loc);
}

migrations_problem :: (schema: [] Type, migrations: [] Orm_Migration, functions: [] Orm_Function, loc := #caller_location) -> string {
    loaded, reason := load_check_library();
    if !loaded {
        skip_note(reason, #location());
        return "";
    }
    if vectors_unavailable(schema, loc) return "";
    sqlite := *compile_time_sqlite;
    replayed: *void;
    name := ":memory:";
    sqlite.open_(temp_c_string(name), *replayed);
    defer sqlite.close_(replayed);
    problem := register_functions(replayed, functions);
    if problem return problem;
    for migrations {
        if sqlite.exec_(replayed, temp_c_string(it.sql), null, null, null) != 0 {
            return tprint("migration %: %", it.name, c_string_to_text(sqlite.errmsg_(replayed)));
        }
    }
    models: *void;
    sqlite.open_(temp_c_string(name), *models);
    defer sqlite.close_(models);
    problem = register_functions(models, functions);
    if problem return problem;
    ddl := kept_schema_sql(schema);
    if sqlite.exec_(models, temp_c_string(ddl), null, null, null) != 0 {
        return tprint("the schema's own DDL fails: %", c_string_to_text(sqlite.errmsg_(models)));
    }
    for ordered_schema(schema, #code,null) {
        table := table_name(it);
        quoted_table := replace(table, "'", "''",, temp);
        indexes := single_text(models, tprint("SELECT group_concat(quote(name)) FROM pragma_index_list('%') WHERE origin = 'c'", quoted_table));
        for query: DESCRIBE_TABLE {
            sql := replace(query, "%TABLE%", quoted_table,, temp);
            sql = replace(sql, "%INDEXES%", indexes,, temp);
            want := single_text(models, sql);
            have := single_text(replayed, sql);
            if want != have {
                if !have && it_index == 0 return tprint("the models have a table % that the migrations never create", table);
                return tprint("the migrations and the model disagree about table %: the migrations give %, and the model wants %", table, ifx have then tprint("[%]", have) else "nothing like it", ifx want then tprint("[%]", want) else "none");
            }
        }
        for vector: vector_members(cast(*Type_Info_Struct) it) {
            sql := tprint("SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = '%1' AND sql LIKE %2", replace(vector.table, "'", "''",, temp), "'%USING vec1(%'");
            if single_text(replayed, sql,, temp) != "1" return tprint("the models have a vector table % (for %.%) that the migrations never create", vector.table, table, vector.member);
            columns := tprint("SELECT group_concat(name, ',') FROM (SELECT name FROM pragma_table_info('%') ORDER BY cid)", replace(vector.table, "'", "''",, temp));
            want := single_text(models, columns,, temp);
            have := single_text(replayed, columns,, temp);
            if want != have return tprint("the migrations give the vector table % the columns (%), and the model's @vector_filter members want (%)", vector.table, have, want);
            if vector_filters(cast(*Type_Info_Struct) it).count {
                trigger := tprint("SELECT count(*) FROM sqlite_schema WHERE type = 'trigger' AND name = '%_key'", replace(vector.table, "'", "''",, temp));
                if single_text(replayed, trigger,, temp) != "1" return tprint("the migrations never create the trigger %_key, which copies the @vector_filter columns of % into %. A plan for an empty database prints it: plan_as_sql(plan_schema(db, schema))", vector.table, table, vector.table);
            }
        }
    }
    return "";
}

DESCRIBE_TABLE :: string.[
    "SELECT group_concat(name || ' ' || upper(type) || ' ' || CASE WHEN pk AND NOT EXISTS (SELECT 1 FROM pragma_index_list('%TABLE%') WHERE origin = 'pk') THEN 0 ELSE \"notnull\" END || ' ' || coalesce(dflt_value, '-') || ' ' || pk, ', ') FROM (SELECT * FROM pragma_table_info('%TABLE%') ORDER BY name)",
    "SELECT group_concat(\"from\" || '>' || \"table\" || '.' || coalesce(\"to\", '') || ' ' || on_update || ' ' || on_delete, ', ') FROM (SELECT * FROM pragma_foreign_key_list('%TABLE%') ORDER BY \"from\")",
    // Unique constraints. The columns in order, as the planner compares them.
    "SELECT group_concat(columns, ', ') FROM (SELECT 'UNIQUE(' || (SELECT group_concat(name, ', ') FROM (SELECT name FROM pragma_index_info(il.name) ORDER BY seqno)) || ')' AS columns FROM pragma_index_list('%TABLE%') AS il WHERE origin = 'u' ORDER BY columns)",
    // Indexes. A model can't say one with a WHERE, or on an expression, so those are the migrations' own unless the model has that name.
    #string SQL
        SELECT group_concat(definition, ', ') FROM (
            SELECT il.name || ' ' || CASE il."unique" WHEN 1 THEN 'UNIQUE' ELSE '' END || '('
                || (SELECT group_concat(coalesce(name, 'an expression'), ', ') FROM (SELECT name FROM pragma_index_info(il.name) ORDER BY seqno))
                || ')' || CASE il.partial WHEN 1 THEN ' WHERE ...' ELSE '' END AS definition
            FROM pragma_index_list('%TABLE%') AS il
            WHERE il.origin = 'c' AND (il.name IN (%INDEXES%) OR il."unique" OR NOT (il.partial OR EXISTS (SELECT 1 FROM pragma_index_info(il.name) WHERE cid = -2)))
            ORDER BY il.name)
SQL,
    "SELECT 'strict=' || strict || ' without_rowid=' || wr FROM pragma_table_list('%TABLE%')",
];

single_text :: (db: *void, sql: string) -> string {
    sqlite := *compile_time_sqlite;
    statement: *void;
    if sqlite.prepare_(db, temp_c_string(sql), cast(s32) sql.count, *statement, null) != 0 return "";
    defer sqlite.finalize_(statement);
    if sqlite.step_(statement) != C.ROW return "";
    return copy_string(c_string_to_text(sqlite.column_text_(statement, 0)));
}
