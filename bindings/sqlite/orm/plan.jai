// Comparing models with a live database, and bringing it into line when you say so. Nothing here runs by itself: a plan
// is a value you look at, apply, or write out as a migration file.

#scope_export

// What a [Plan_Step] does.
Plan_Step_Kind :: enum u8 {
    CREATE_TABLE;
    CREATE_INDEX;
    CHANGE_INDEX;      // An index of the same name now has other columns.
    ADD_COLUMN;
    RENAME_COLUMN;     // Declared with @renamed_from. Renames are never guessed.
    DROP_COLUMN;       // Loses data.
    REBUILD;           // The table is recreated and its rows copied: SQLite's twelve-step procedure.
    BLOCKED;           // Can't be done by any plan; `note` says why.
}

// What `apply_plan` may do. Tables, indexes, and columns that are nullable or have a default are ADDITIVE.
Plan_Allow :: enum_flags u8 {
    ADDITIVE;
    RENAME;
    DROP_COLUMN;
    REBUILD;
}

// One change in a [Schema_Plan]. Its strings belong to the plan.
Plan_Step :: struct {
    kind: Plan_Step_Kind;
    table: string;
    column: string;
    sql: string;         // Empty when BLOCKED.
    note: string;
    loses_data: bool;
}

// What [plan_schema] returns. Release it with [free_plan].
Schema_Plan :: struct {
    steps: [] Plan_Step;
    allocator: Allocator;
    schema_version: int;    // Of the database it was made from: SQLite counts each change of its schema.
}

// Compares models with the database and returns what would bring it into line, changing nothing. An empty plan means
// they agree. It compares what SQLite reports (columns, types, NOT NULL, defaults, keys, foreign keys, unique
// constraints, indexes, STRICT, WITHOUT ROWID) rather than SQL text, against the same models loaded into a private
// in-memory database. Tables and indexes it doesn't know are left alone, and CHECK constraints aren't compared.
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
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     plan, err := plan_schema(db, Type.[User]);
//     defer free_plan(*plan);
//     assert(err.kind == .NONE && plan.steps[0].kind == .CREATE_TABLE);
// }
// ```
plan_schema :: (db: $D, $schema: [] Type, $call := #caller_code) -> Schema_Plan, Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    MODELS :: #run schema_models(schema, call);
    plan, err := plan_models(orm_db(db), MODELS);
    return plan, err;
} @UseResult

// Applies a plan, or nothing: if any step isn't allowed or is BLOCKED, it says which and changes nothing. There is no
// default for `allow`, so the risk is written at the call. Everything runs in one transaction. A REBUILD turns foreign
// keys off around that transaction, which is the only way to keep child rows from being cascaded away, checks them
// before committing, and restores them afterwards. It refuses to run inside an open transaction.
//
// A plan is for the schema it was made from. If that has changed since, by anyone, this changes nothing, and you make a new plan. A REBUILD is a copy: each
// kept column is stored as it was, and the rows are compared before the old table goes. What would make other values of them, such as a number that
// becomes text or a reference to another key, is BLOCKED: see Migrations in the README for how to do it.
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
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     plan, err := plan_schema(db, Type.[User]);
//     defer free_plan(*plan);
//     assert(apply_plan(db, plan, allow = .ADDITIVE).kind == .NONE);
//     assert(check_schema(db, Type.[User]).kind == .NONE);
// }
// ```
//
// A plan with more in it names what it may do: `allow = .ADDITIVE | .RENAME | .DROP_COLUMN | .REBUILD`.
apply_plan :: (db: $D, plan: Schema_Plan, allow: Plan_Allow) -> Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    return apply_steps(orm_db(db), plan, allow);
}

// The plan as the text of a migration file, for review and for [migrate]. BLOCKED steps become comments, since a plan
// that has them can't run as it stands. In temporary storage.
plan_as_sql :: (plan: Schema_Plan) -> string {
    b: String_Builder;
    b.allocator = temp;
    for plan.steps if it.kind == .REBUILD {
        append(*b, "-- orm: foreign-keys-off\n");
        break;
    }
    for plan.steps {
        if it.note print_to_builder(*b, "-- %: %\n", it.kind, it.note);
        if it.sql print_to_builder(*b, "%;\n", it.sql);
    }
    return builder_to_string(*b,, temp);
} @UseResult

// Frees a [Schema_Plan] under the allocator it was made with, and zeroes it. Safe twice, and on a zero or failed value.
free_plan :: (plan: *Schema_Plan) {
    if !plan.allocator.proc return;
    push_allocator(plan.allocator);
    for plan.steps {
        free(it.table);
        free(it.column);
        free(it.sql);
        free(it.note);
    }
    array_free(plan.steps);
    plan.* = .{};
}

// An error unless the database matches the models. Cheap enough for startup, a handful of PRAGMA queries per table. It
// changes nothing, so it is a way to notice drift and refuse to run, without adopting automatic changes.
check_schema :: (db: $D, $schema: [] Type, $call := #caller_code) -> Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    MODELS :: #run schema_models(schema, call);
    plan, err := plan_models(orm_db(db), MODELS,, temp);
    if err.kind return err;
    if !plan.steps.count return .{};
    first := plan.steps[0];
    what := ifx first.column then tprint("%.%", first.table, first.column) else first.table;
    return orm_error(.SCHEMA, tprint("the database differs from the models in % place(s). First: % %. %", plan.steps.count, first.kind, what, first.note));
}

#scope_module

Column_Rename :: struct { from: string; to: string; }

Schema_Model :: struct {
    table: string;
    create_sql: string;     // CREATE TABLE "table".
    rebuild_sql: string;    // The same, as "orm_new_table".
    index_sql: string;
    renames: [] Column_Rename;
    json_arrays: [] string;      // @json columns that are fixed arrays: see [has_blob_check].
    vector_tables: [] string;    // The vec1 tables of its @vector members,
    vectors_sql: string;         // and the DDL making any that are missing, with their triggers.
    vector_columns: string;      // The columns each should have: "vector,year".
}

schema_models :: (schema: [] Type, call: Code) -> [] Schema_Model {
    out: [..] Schema_Model;
    for ordered_schema(schema, call) {
        problem := model_problem(it);
        if problem {
            report_at_call(problem, call);
            return out;
        }
        m: Schema_Model;
        m.table = table_name(it);
        m.create_sql = create_table_sql(it, if_not_exists = false);
        m.rebuild_sql = create_table_sql(it, if_not_exists = false, name = tprint("orm_new_%", m.table));
        m.index_sql = create_indexes_sql(it);
        m.vectors_sql = create_vectors_sql(it);
        vector_tables: [..] string;
        for vector: vector_members(cast(*Type_Info_Struct) it) array_add(*vector_tables, vector.table);
        m.vector_tables = vector_tables;
        m.vector_columns = vector_table_columns(cast(*Type_Info_Struct) it);
        renames: [..] Column_Rename;
        json_arrays: [..] string;
        for c: columns_for_checks(cast(*Type_Info_Struct) it) {
            if c.renamed_from array_add(*renames, .{c.renamed_from, c.name});
            if c.as_json && fixed_blob_size(c.value_type) array_add(*json_arrays, c.name);
        }
        m.renames = renames;
        m.json_arrays = json_arrays;
        array_add(*out, m);
    }
    return out;
}

Live_Column :: struct {
    name: string;
    type: string;
    notnull: int;
    dflt_value: Orm_Nullable(string);
    pk: int;
}

Live_Key :: struct {
    from_: string;
    table_: string;
    to_: Orm_Nullable(string);
    on_update: string;
    on_delete: string;
}

Live_Index :: struct {
    name: string;
    is_unique: int;
    origin: string;
    columns: string;
    partial: int;             // It has a WHERE, which no model's index has.
    sql: Orm_Nullable(string);
}

// An integer key that is the rowid is never NULL, whether its definition says NOT NULL or not, so that says nothing here. Any other key has
// an index of origin 'pk'.
COLUMNS_SQL :: #string SQL
    SELECT name, type, CASE WHEN pk AND NOT EXISTS (SELECT 1 FROM pragma_index_list(?1) WHERE origin = 'pk') THEN 0 ELSE "notnull" END AS "notnull", dflt_value, pk
    FROM pragma_table_info(?1) ORDER BY cid
SQL;
KEYS_SQL :: "SELECT \"from\" AS from_, \"table\" AS table_, \"to\" AS to_, on_update, on_delete FROM pragma_foreign_key_list(?) ORDER BY id, seq";
INDEXES_SQL :: #string SQL
    SELECT il.name, il."unique" AS is_unique, il.origin, il.partial,
           coalesce((SELECT group_concat(ii.name) FROM (SELECT name FROM pragma_index_info(il.name) ORDER BY seqno) AS ii), '') AS columns,
           (SELECT sql FROM sqlite_schema WHERE type = 'index' AND name = il.name) AS sql
    FROM pragma_index_list(?) AS il ORDER BY il.name
SQL;

Live_Table :: struct {
    columns: [] Live_Column;
    keys: [] Live_Key;
    indexes: [] Live_Index;
    strict: int;
    without_rowid: int;
    autoincrement: bool;
    checks: int;              // How many CHECK it has,
    collations: int;          // and how many COLLATE.
    generated: string;        // Its generated columns, which aren't in `columns`.
}

read_live_table :: (db: Sqlite_Db, table: string) -> Live_Table, Sqlite_Error {
    out: Live_Table;
    err: Sqlite_Error;
    out.columns, err = fetch(db, Live_Column, COLUMNS_SQL, table);
    if err.kind return out, err;
    out.keys, err = fetch(db, Live_Key, KEYS_SQL, table);
    if err.kind return out, err;
    out.indexes, err = fetch(db, Live_Index, INDEXES_SQL, table);
    if err.kind return out, err;
    Options :: struct { strict: int; wr: int; }
    options: [] Options;
    options, err = fetch(db, Options, "SELECT strict, wr FROM pragma_table_list(?)", table);
    if err.kind return out, err;
    if options.count {
        out.strict = options[0].strict;
        out.without_rowid = options[0].wr;
    }
    definitions: [] Stored_Sql;
    definitions, err = fetch(db, Stored_Sql, "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = ? AND sql IS NOT NULL", table);
    if err.kind return out, err;
    // A table can have it without being in sqlite_sequence, where it only appears with its first row.
    if definitions.count {
        out.autoincrement = count_word(definitions[0].sql, "AUTOINCREMENT") > 0;
        out.checks = count_word(definitions[0].sql, "CHECK");
        out.collations = count_word(definitions[0].sql, "COLLATE");
    }
    out.generated, err = query_value(db, string, "SELECT coalesce(group_concat(name, ', '), '') FROM pragma_table_xinfo(?) WHERE hidden IN (2, 3)", table);
    return out, err;
}

// How often this word is in the SQL, outside quotes and comments. For keywords that can't be a name.
count_word :: (sql: string, word: string) -> int {
    count := 0;
    i := 0;
    while i < sql.count {
        c := sql[i];
        if c == #char "'" || c == #char "\"" || c == #char "`" || c == #char "[" {
            end := ifx c == #char "[" then #char "]" else c;
            i += 1;
            while i < sql.count && sql[i] != end i += 1;
            i += 1;
        } else if c == #char "-" && i + 1 < sql.count && sql[i + 1] == #char "-" {
            while i < sql.count && sql[i] != #char "\n" i += 1;
        } else if c == #char "/" && i + 1 < sql.count && sql[i + 1] == #char "*" {
            i += 2;
            while i + 1 < sql.count && !(sql[i] == #char "*" && sql[i + 1] == #char "/") i += 1;
            i += 2;
        } else if is_word_character(c) {
            start := i;
            while i < sql.count && is_word_character(sql[i]) i += 1;
            if equal_ignoring_case(slice(sql, start, i - start), word) count += 1;
        } else {
            i += 1;
        }
    }
    return count;
}

add_step :: (steps: *[..] Plan_Step, kind: Plan_Step_Kind, table: string, column: string, sql: string, note: string, loses_data := false) {
    step: Plan_Step;
    step.kind = kind;
    step.table = copy_string(table);
    step.column = copy_string(column);
    step.sql = copy_string(sql);
    step.note = copy_string(note);
    step.loses_data = loses_data;
    array_add(steps, step);
}

find_live_column :: (columns: [] Live_Column, name: string) -> *Live_Column {
    for * columns if equal_ignoring_case(it.name, name) return it;
    return null;
}

equal_ignoring_case :: (a: string, b: string) -> bool {
    if a.count != b.count return false;
    for i: 0..a.count - 1 if to_lower(a[i]) != to_lower(b[i]) return false;
    return true;
}

same_default :: (a: Orm_Nullable(string), b: Orm_Nullable(string)) -> bool {
    if a.has_value != b.has_value return false;
    return !a.has_value || a.value == b.value;
}

// `1.5` and `1.50` are the same default for a REAL column, and no reason to make the table again.
same_number :: (a: Orm_Nullable(string), b: Orm_Nullable(string)) -> bool {
    if !a.has_value || !b.has_value return false;
    x, x_ok, x_rest := string_to_float64(a.value);
    y, y_ok, y_rest := string_to_float64(b.value);
    return x_ok && y_ok && !x_rest && !y_rest && x == y;
}

// ALTER TABLE ADD COLUMN takes only a constant default. PRAGMA table_info gives an expression without its parentheses,
// so this looks for what a constant can be: a number, a string, a blob, NULL, TRUE or FALSE.
default_needs_rebuild :: (value: string) -> bool {
    if !value.count return false;
    upper := to_upper_copy(value,, temp);
    if upper == "NULL" || upper == "TRUE" || upper == "FALSE" return false;
    first := value[0];
    if first == #char "'" return false;
    if (first == #char "x" || first == #char "X") && value.count > 1 && value[1] == #char "'" return false;
    _, ok, rest := string_to_float64(value);
    return !ok || rest.count > 0;
}

// Is what a column of one declared type holds the same in one of the other? `VARCHAR(20)` is TEXT to SQLite, and BOOLEAN a number. Numbers stay equal as INTEGER
// or REAL, or the copy stops: rebuild_script compares them.
stored_alike :: (from: string, to: string) -> bool {
    is_number :: (affinity: string) -> bool { return affinity == "INTEGER" || affinity == "REAL" || affinity == "NUMERIC"; }
    a, b := affinity(from), affinity(to);
    return a == b || (is_number(a) && is_number(b));
}

// By SQLite's own rules, in its order: https://sqlite.org/datatype3.html#determination_of_column_affinity
affinity :: (type: string) -> string {
    upper := to_upper_copy(type,, temp);
    has :: (text: string, part: string) -> bool { return contains(text, part); }
    if has(upper, "INT") return "INTEGER";
    if has(upper, "CHAR") || has(upper, "CLOB") || has(upper, "TEXT") return "TEXT";
    if has(upper, "BLOB") || !upper return "BLOB";
    if has(upper, "REAL") || has(upper, "FLOA") || has(upper, "DOUB") return "REAL";
    return "NUMERIC";
}

// The column that a live foreign key refers to. One that names none means the primary key.
referenced_column :: (db: Sqlite_Db, key: Live_Key) -> string, Sqlite_Error {
    if key.to_.has_value return key.to_.value, .{};
    name, err := query_value(db, string, "SELECT coalesce((SELECT group_concat(name) FROM pragma_table_info(?) WHERE pk), '')", key.table_,, temp);
    return name, err;
}

// The names of the primary key's columns in their order, as they're called after the renames.
key_columns_of :: (columns: [] Live_Column, renames: [] Column_Rename) -> string {
    b: String_Builder;
    b.allocator = temp;
    for place: 1..columns.count {
        for columns if it.pk == place {
            name := it.name;
            for renames if it.from == name name = it.to;
            print_to_builder(*b, "%,", to_lower_copy(name,, temp));
        }
    }
    return builder_to_string(*b,, temp);
}

// Does a member of a unique constraint, in the wanted table, include this column?
in_unique_constraint :: (indexes: [] Live_Index, column: string) -> bool {
    for indexes {
        if it.origin != "u" continue;
        for split(it.columns, ",",, temp) if it == column return true;
    }
    return false;
}

// Is the key the rowid? Then it's one integer, and has no index.
is_rowid_key :: (table: Live_Table) -> bool {
    for table.indexes if it.origin == "pk" return false;
    return true;
}

has_key_on :: (keys: [] Live_Key, column: string) -> bool {
    for keys if it.from_ == column return true;
    return false;
}

// A @json column that is a fixed array used to be created with a check that its text is as long as the array's bytes. So
// hardly anything could be stored in it. Other checks aren't compared, as they may be the user's, but this one is the ORM's own.
has_blob_check :: (table_sql: string, column: string) -> bool {
    return contains(table_sql, tprint("CHECK (length(%) = ", sql_name(column))) || contains(table_sql, tprint("OR length(%) = ", sql_name(column)));
}

plan_models :: (db: Sqlite_Db, models: [] Schema_Model) -> Schema_Plan, Sqlite_Error {
    plan: Schema_Plan;
    steps: [..] Plan_Step;
    version, version_error := query_value(db, int, "PRAGMA schema_version");
    if version_error.kind return plan, version_error;

    // The models, in a database of their own: SQLite tells us what they mean, in the same words it uses for the real one.
    shadow, err := open_sqlite(":memory:");
    if err.kind return plan, err;
    defer close(*shadow);
    for models {
        err = exec(shadow, it.create_sql);
        if !err.kind err = exec(shadow, it.index_sql);
        if err.kind {
            out := err;
            out.message = tprint("table %: %", it.table, err.message);
            return plan, out;
        }
    }

    for model: models {
        exists: int;
        exists, err = query_value(db, int, "SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", model.table);
        if err.kind {
            free_steps(*steps);
            return plan, err;
        }
        if !exists {
            add_step(*steps, .CREATE_TABLE, model.table, "", model.create_sql, "");
            statements := split(model.index_sql, ";\n",, temp);
            for statements if it add_step(*steps, .CREATE_INDEX, model.table, "", it, "");
        } else {
            err = plan_table(*steps, db, shadow, model, models);
            if err.kind {
                free_steps(*steps);
                return plan, err;
            }
        }
        // A vec1 table is made once and never rebuilt here: its own shadow tables are vec1's business, and only the
        // model's table is compared.
        missing_vectors := false;
        for model.vector_tables {
            found: int;
            found, err = query_value(db, int, "SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", it);
            if err.kind {
                free_steps(*steps);
                return plan, err;
            }
            if !found {
                missing_vectors = true;
                continue;
            }
            // vec1 tables can't gain or lose columns, so a change to the @vector_filter columns is for you to make.
            have: string;
            have, err = query_value(db, string, "SELECT group_concat(name, ',') FROM (SELECT name FROM pragma_table_info(?) ORDER BY cid)", it,, temp);
            if err.kind {
                free_steps(*steps);
                return plan, vector_hint(err);
            }
            if have != model.vector_columns {
                add_step(*steps, .BLOCKED, it, "", "", tprint("the vec1 table % has the columns (%), and the model's @vector_filter members want (%). A vec1 table can't gain or lose columns, so the planner won't change it: see the README's Vector members for how to remake it", it, have, model.vector_columns));
            }
        }
        if missing_vectors {
            add_step(*steps, .CREATE_TABLE, model.table, "", trim_right(model.vectors_sql, ";\n"), "the vec1 tables of its @vector members, and their triggers");
        }
    }
    now: int;
    now, err = query_value(db, int, "PRAGMA schema_version");
    if !err.kind && now != version err = orm_error(.SCHEMA, "the schema was changed while this looked at it. Try again");
    if err.kind {
        free_steps(*steps);
        return plan, err;
    }
    plan.steps = steps;
    plan.allocator = context.allocator;
    plan.schema_version = version;
    return plan, .{};
}

free_steps :: (steps: *[..] Plan_Step) {
    p: Schema_Plan;
    p.steps = steps.*;
    p.allocator = context.allocator;
    free_plan(*p);
    steps.count = 0;
    steps.data = null;
    steps.allocated = 0;
}

plan_table :: (steps: *[..] Plan_Step, db: Sqlite_Db, shadow: Sqlite_Db, model: Schema_Model, models: [] Schema_Model) -> Sqlite_Error {
    table := model.table;
    live, err := read_live_table(db, table,, temp);
    if err.kind return err;
    want:, err = read_live_table(shadow, table,, temp);
    if err.kind return err;

    rebuild_reasons: [..] string;
    rebuild_reasons.allocator = temp;
    lost: [..] string;
    lost.allocator = temp;
    renames: [..] Column_Rename;
    renames.allocator = temp;
    additions: [..] *Live_Column;
    additions.allocator = temp;
    blocked := false;

    // Declared renames first, so those columns aren't seen as one dropped and one added.
    for model.renames {
        rename := it;
        if find_live_column(live.columns, rename.to) continue;       // Already done: a note left in the model is fine.
        if !find_live_column(live.columns, rename.from) continue;
        array_add(*renames, rename);
    }
    renamed_to :: (renames: [] Column_Rename, name: string) -> string {
        for renames if it.from == name return it.to;
        return name;
    }

    for * column: want.columns {
        from := column.name;
        for renames if it.to == column.name from = it.from;
        have := find_live_column(live.columns, from);
        if !have {
            array_add(*additions, column);
            continue;
        }
        if !equal_ignoring_case(have.type, column.type) {
            if !stored_alike(have.type, column.type) {
                add_step(steps, .BLOCKED, table, column.name, "", tprint("% changes type from % to %, and a copy can't tell what its values become. See Migrations in the README for the steps", column.name, have.type, column.type));
                blocked = true;
                continue;
            }
            array_add(*rebuild_reasons, tprint("% changes type from % to %", column.name, have.type, column.type));
        }
        if have.notnull != column.notnull {
            array_add(*rebuild_reasons, tprint("% becomes %", column.name, ifx column.notnull then "NOT NULL" else "nullable"));
        }
        if !same_default(have.dflt_value, column.dflt_value) && !(column.type == "REAL" && same_number(have.dflt_value, column.dflt_value)) {
            array_add(*rebuild_reasons, tprint("% changes default", column.name));
        }
        if have.pk != column.pk array_add(*rebuild_reasons, tprint("% changes in the primary key", column.name));
    }

    // A reference that points to another table or column holds keys of the old one. Copied, they'd be taken for keys of the new one.
    for l: live.keys {
        for w: want.keys {
            if w.from_ != renamed_to(renames, l.from_) continue;
            was:, err = referenced_column(db, l);
            if err.kind return err;
            for m: models if equal_ignoring_case(m.table, l.table_) for m.renames if it.from == was was = it.to;
            if equal_ignoring_case(l.table_, w.table_) && equal_ignoring_case(was, w.to_.value) continue;
            add_step(steps, .BLOCKED, table, w.from_, "", tprint("% refers to %.% now, and its values are from %.%. See Migrations in the README for the steps", w.from_, w.table_, w.to_.value, l.table_, was));
            blocked = true;
        }
    }
    // One that names no column means the primary key, whichever that is.
    if key_columns_of(live.columns, renames) != key_columns_of(want.columns, .[]) {
        others: [] Stored_Sql;
        others, err = query_all(db, Stored_Sql, "SELECT DISTINCT s.name AS sql FROM sqlite_schema AS s, pragma_foreign_key_list(s.name) AS k WHERE s.type = 'table' AND k.\"table\" = ? COLLATE NOCASE AND k.\"to\" IS NULL", table,, temp);
        if err.kind return err;
        if others.count {
            add_step(steps, .BLOCKED, table, "", "", tprint("its primary key changes, and % refers to the primary key without naming it, so its values would be taken for other rows. See Migrations in the README for the steps", others[0].sql));
            blocked = true;
        }
    }

    droppable: [..] string;
    droppable.allocator = temp;
    for * column: live.columns {
        name := renamed_to(renames, column.name);
        if find_live_column(want.columns, name) continue;
        array_add(*lost, column.name);
        // SQLite refuses DROP COLUMN for these, so they take the long way round.
        indexed := false;
        for live.indexes {
            for part: split(it.columns, ",",, temp) if part == column.name indexed = true;
        }
        if column.pk || indexed || has_key_on(live.keys, column.name) {
            array_add(*rebuild_reasons, tprint("% is dropped, and it is a key or is indexed", column.name));
        } else {
            array_add(*droppable, column.name);
        }
    }

    old_checks := 0;    // The ORM's own by mistake, which nobody misses.
    if model.json_arrays.count {
        table_sql: string;
        table_sql, err = query_value(db, string, "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = ?", table,, temp);
        if err.kind return err;
        for model.json_arrays {
            from := it;
            for rename: renames if rename.to == it from = rename.from;
            if !has_blob_check(table_sql, from) continue;
            old_checks += 1;
            array_add(*rebuild_reasons, tprint("% has a check for the size of a blob, and it's JSON", it));
        }
    }

    // Foreign keys, compared as whole rows.
    if !same_keys(live.keys, want.keys, renames) array_add(*rebuild_reasons, "its foreign keys change");

    // Unique constraints come from the table's definition, so changing them takes a rebuild.
    if !same_unique_constraints(live.indexes, want.indexes, renames) array_add(*rebuild_reasons, "its unique constraints change");

    if live.strict != want.strict array_add(*rebuild_reasons, ifx want.strict then "it becomes STRICT" else "it stops being STRICT");
    if live.without_rowid != want.without_rowid array_add(*rebuild_reasons, "WITHOUT ROWID changes");

    // Orm_Columns to add.
    for additions {
        needs_value := it.notnull != 0 && !it.dflt_value.has_value && it.pk == 0;
        if needs_value {
            add_step(steps, .BLOCKED, table, it.name, "", tprint("% is NOT NULL with no @default, so existing rows would have no value. Give it a @default or make it Orm_Nullable", it.name));
            blocked = true;
            continue;
        }
        if it.pk array_add(*rebuild_reasons, tprint("% is added to the primary key", it.name));
        else if it.dflt_value.has_value && default_needs_rebuild(it.dflt_value.value) array_add(*rebuild_reasons, tprint("% is added with an expression default", it.name));
        else if in_unique_constraint(want.indexes, it.name) array_add(*rebuild_reasons, tprint("% is added with a UNIQUE constraint", it.name));
        else if has_key_on(want.keys, it.name) && it.dflt_value.has_value && it.dflt_value.value != "NULL" array_add(*rebuild_reasons, tprint("% is added with a foreign key and a default", it.name));
    }
    if blocked return .{};

    if rebuild_reasons.count {
        if live.autoincrement && !is_rowid_key(want) array_add(*rebuild_reasons, "it loses AUTOINCREMENT, which needs an integer key");
        // What a model can't say goes with the old table.
        if live.checks - old_checks > want.checks       array_add(*rebuild_reasons, "it loses a CHECK that the model doesn't have");
        if live.collations > want.collations array_add(*rebuild_reasons, "it loses a COLLATE");
        if live.generated                    array_add(*rebuild_reasons, tprint("it loses the generated columns %", live.generated));
        script := rebuild_script(db, model, live, want, renames);
        lost_text := ifx lost.count then tprint(". Drops %, losing its data", join(..lost, ", ",, temp)) else "";
        add_step(steps, .REBUILD, table, "", script, tprint("%1: %2%3", table, join(..rebuild_reasons, "; ",, temp), lost_text), loses_data = lost.count > 0);
        return .{};
    }

    // Simple changes, one statement each.
    for renames {
        sql := tprint("ALTER TABLE % RENAME COLUMN % TO %", sql_name(table), sql_name(it.from), sql_name(it.to));
        add_step(steps, .RENAME_COLUMN, table, it.to, sql, tprint("from %", it.from));
    }
    for additions {
        definition := column_definition_from(model.create_sql, it.name);
        sql := tprint("ALTER TABLE % ADD COLUMN %", sql_name(table), definition);
        add_step(steps, .ADD_COLUMN, table, it.name, sql, "");
    }
    for droppable {
        sql := tprint("ALTER TABLE % DROP COLUMN %", sql_name(table), sql_name(it));
        add_step(steps, .DROP_COLUMN, table, it, sql, tprint("column % would be dropped, losing its data", it), loses_data = true);
    }

    // Indexes declared by the model. An index the model doesn't name is left alone.
    for wanted: want.indexes {
        if wanted.origin != "c" continue;
        have: *Live_Index;
        for * live.indexes if it.name == wanted.name have = it;
        if !have {
            add_step(steps, .CREATE_INDEX, table, "", wanted.sql.value, "");
        } else if have.columns != mapped_columns(wanted.columns, renames) || have.is_unique != wanted.is_unique || have.partial {
            add_step(steps, .CHANGE_INDEX, table, "", tprint("DROP INDEX %;\n%", sql_name(wanted.name), wanted.sql.value), tprint("index % changes", wanted.name));
        }
    }
    return .{};
}

// The live name of a wanted list of columns, under pending renames.
mapped_columns :: (columns: string, renames: [] Column_Rename) -> string {
    if !renames.count return columns;
    parts := split(columns, ",",, temp);
    for * parts {
        for rename: renames if it.* == rename.to it.* = rename.from;
    }
    return join(..parts, ",",, temp);
}

same_keys :: (live: [] Live_Key, want: [] Live_Key, renames: [] Column_Rename) -> bool {
    if live.count != want.count return false;
    for w: want {
        from := w.from_;
        for renames if it.to == from from = it.from;
        found := false;
        for l: live {
            if l.from_ == from && equal_ignoring_case(l.table_, w.table_) && same_default(l.to_, w.to_) && l.on_update == w.on_update && l.on_delete == w.on_delete found = true;
        }
        if !found return false;
    }
    return true;
}

same_unique_constraints :: (live: [] Live_Index, want: [] Live_Index, renames: [] Column_Rename) -> bool {
    count_unique :: (list: [] Live_Index) -> int {
        n := 0;
        for list if it.origin == "u" n += 1;
        return n;
    }
    if count_unique(live) != count_unique(want) return false;
    for w: want {
        if w.origin != "u" continue;
        columns := mapped_columns(w.columns, renames);
        found := false;
        for l: live if l.origin == "u" && l.columns == columns found = true;
        if !found return false;
    }
    return true;
}

// The text of one column's definition, from a CREATE TABLE this module wrote: it starts with the quoted name, and ends
// at a comma or parenthesis outside any quotes or brackets.
column_definition_from :: (create_sql: string, column: string) -> string {
    open_at := find_index_from_left(create_sql, #char "(");
    i := open_at + 1;
    depth := 0;
    start := i;
    while i < create_sql.count {
        c := create_sql[i];
        if c == #char "\"" || c == #char "'" {
            quote := c;
            i += 1;
            while i < create_sql.count && create_sql[i] != quote i += 1;
        } else if c == #char "(" {
            depth += 1;
        } else if c == #char ")" && depth > 0 {
            depth -= 1;
        } else if (c == #char "," || c == #char ")") && depth == 0 {
            piece := trim(slice(create_sql, start, i - start));
            if begins_with(piece, sql_name(column)) return piece;
            start = i + 1;
        }
        i += 1;
    }
    return sql_name(column);
}

// SQLite's twelve steps, minus the parts around the transaction, which [apply_steps] and [migrate] do.
rebuild_script :: (db: Sqlite_Db, model: Schema_Model, live: Live_Table, want: Live_Table, renames: [] Column_Rename) -> string {
    table := sql_name(model.table);
    fresh := sql_name(tprint("orm_new_%", model.table));

    columns: String_Builder;
    columns.allocator = temp;
    sources: String_Builder;
    sources.allocator = temp;
    copied := 0;
    for column: want.columns {
        from := column.name;
        for renames if it.to == column.name from = it.from;
        if !find_live_column(live.columns, from) continue;
        if copied {
            append(*columns, ", ");
            append(*sources, ", ");
        }
        append(*columns, sql_name(column.name));
        append(*sources, sql_name(from));
        copied += 1;
    }

    b: String_Builder;
    b.allocator = temp;
    append(*b, "PRAGMA legacy_alter_table = ON;\n");
    // Only the columns that were there when the plan was made are copied, so one that has come since would go without a word. In a migration file too.
    names := "SELECT coalesce(group_concat(name, ', '), '') FROM (SELECT name FROM pragma_table_xinfo(%) ORDER BY name)";
    text_of :: (name: string) -> string { return tprint("'%'", replace(name, "'", "''",, temp)); }
    known, known_error := query_value(db, string, tprint(names, text_of(model.table)),, temp);
    print_to_builder(*b, "%;\n", stop_unless(tprint("(%) = %", tprint(names, text_of(model.table)), text_of(known)), tprint("% has other columns than when this was written, %", model.table, known)));
    rebuild_sql := model.rebuild_sql;
    keeps_counter := false;
    if live.autoincrement {
        // A model can't say AUTOINCREMENT, so it stays as it was. Without it, the ids of deleted rows would be given out again.
        for want.columns if it.pk {
            key := tprint("% INTEGER PRIMARY KEY", sql_name(it.name));
            at := find_index_from_left(rebuild_sql, key);
            if at < 0 || !is_rowid_key(want) break;
            after := at + key.count;
            rebuild_sql = tprint("%1 AUTOINCREMENT%2", slice(rebuild_sql, 0, after), slice(rebuild_sql, after, rebuild_sql.count - after));
            keeps_counter = true;
        }
    }
    print_to_builder(*b, "%;\n", rebuild_sql);
    kept := builder_to_string(*columns,, temp);
    were := builder_to_string(*sources,, temp);
    print_to_builder(*b, "INSERT INTO % (%) SELECT % FROM %;\n", fresh, kept, were, table);
    // Before the old table goes: the same rows?
    print_to_builder(*b, "%;\n", stop_unless(tprint("(SELECT count(*) FROM %) = (SELECT count(*) FROM %)", fresh, table), tprint("the copy of % has another number of rows", model.table)));
    if copied print_to_builder(*b, "%;\n", stop_unless(tprint("NOT EXISTS (SELECT % FROM % EXCEPT SELECT % FROM %)", were, table, kept, fresh), tprint("the copy of % has other values", model.table)));
    if keeps_counter {
        // The last id given out, which may be of a row that is gone.
        old_name := replace(model.table, "'", "''",, temp);
        new_name := tprint("orm_new_%", old_name);
        print_to_builder(*b, "DELETE FROM sqlite_sequence WHERE name = '%';\n", new_name);
        print_to_builder(*b, "INSERT INTO sqlite_sequence (name, seq) SELECT '%', seq FROM sqlite_sequence WHERE name = '%';\n", new_name, old_name);
    }
    print_to_builder(*b, "DROP TABLE %;\n", table);
    print_to_builder(*b, "ALTER TABLE % RENAME TO %;\n", fresh, table);
    // The model's indexes, then the table's other indexes and triggers as they were: DROP TABLE removed them all.
    if model.index_sql append(*b, model.index_sql);
    for index: live.indexes {
        if index.origin != "c" || !index.sql.has_value continue;
        if contains(model.index_sql, sql_name(index.name)) continue;
        // One on a column that's going away goes with it, and one on a renamed column is written again. Otherwise it is
        // recreated as it was, expressions and all. If an expression names a column that's gone, the plan fails safely.
        missing := false;
        renamed := false;
        parts: [] string;
        if index.columns parts = split(index.columns, ",",, temp);
        for * part: parts {
            for renames if it.from == part.* {
                part.* = it.to;
                renamed = true;
            }
            if !find_live_column(want.columns, part.*) missing = true;
        }
        if missing continue;
        if renamed {
            print_to_builder(*b, "CREATE %1INDEX %2 ON %3 (", ifx index.is_unique then "UNIQUE " else "", sql_name(index.name), table);
            for parts {
                if it_index append(*b, ", ");
                append(*b, sql_name(it));
            }
            append(*b, ");\n");
        } else {
            print_to_builder(*b, "%;\n", index.sql.value);
        }
    }
    triggers, err := query_all(db, Stored_Sql, "SELECT sql FROM sqlite_schema WHERE type = 'trigger' AND tbl_name = ? AND sql IS NOT NULL", model.table,, temp);
    if !err.kind for triggers print_to_builder(*b, "%;\n", it.sql);
    append(*b, "PRAGMA legacy_alter_table = OFF");
    return builder_to_string(*b,, temp);
}

Stored_Sql :: struct { sql: string; }

// A statement that fails unless this is true. SQL has no other way outside a trigger: see error_where.
stop_unless :: (condition: string, message: string) -> string {
    return tprint("SELECT CASE WHEN % THEN 1 ELSE json_extract('{}', 'orm: %') END", condition, replace(message, "'", "''",, temp));
}

allowed_by :: (step: Plan_Step, allow: Plan_Allow) -> bool {
    if step.kind == {
        case .CREATE_TABLE; #through;
        case .CREATE_INDEX; #through;
        case .CHANGE_INDEX; #through;
        case .ADD_COLUMN;
            return (allow & .ADDITIVE) != 0;
        case .RENAME_COLUMN;
            return (allow & .RENAME) != 0;
        case .DROP_COLUMN;
            return (allow & .DROP_COLUMN) != 0;
        case .REBUILD;
            if !(allow & .REBUILD) return false;
            return !step.loses_data || (allow & .DROP_COLUMN) != 0;
    }
    return false;
}

apply_steps :: (db: Sqlite_Db, plan: Schema_Plan, allow: Plan_Allow) -> Sqlite_Error {
    has_rebuild := false;
    for plan.steps {
        if it.kind == .BLOCKED return orm_error(.CONSTRAINT, tprint("apply_plan: blocked on %.%: %. Nothing was changed", it.table, it.column, it.note));
        if !allowed_by(it, allow) {
            return orm_error(.CONSTRAINT, tprint("apply_plan: % on % is not allowed by %. Nothing was changed. %", it.kind, it.table, allow, it.note));
        }
        if it.kind == .REBUILD has_rebuild = true;
    }
    if !plan.steps.count return .{};
    if in_transaction(db) return orm_error(.MISUSE, "apply_plan: a transaction is open. A plan runs in its own, and can't turn foreign keys off inside one");

    restore_foreign_keys := false;
    if has_rebuild {
        was_on, err := query_value(db, int, "PRAGMA foreign_keys");
        if err.kind return err;
        restore_foreign_keys = was_on != 0;
        err = exec(db, "PRAGMA foreign_keys = OFF");
        if err.kind return err;
    }
    defer if restore_foreign_keys exec(db, "PRAGMA foreign_keys = ON");
    defer if has_rebuild exec(db, "PRAGMA legacy_alter_table = OFF");

    err := exec(db, "BEGIN IMMEDIATE");
    if err.kind return err;
    defer if in_transaction(db) exec(db, "ROLLBACK");

    // Under the write lock, so nobody changes it any more.
    version: int;
    version, err = query_value(db, int, "PRAGMA schema_version");
    if err.kind return err;
    if version != plan.schema_version return orm_error(.SCHEMA, "apply_plan: the schema has changed since this plan was made, so it may say too little. Nothing was changed. Make a new plan, and look at it");

    for plan.steps {
        err = exec(db, it.sql);
        if err.kind {
            out := without_path_error(err);
            out.message = tprint("apply_plan: % on %: %. Nothing was changed", it.kind, it.table, out.message);
            return out;
        }
    }
    if has_rebuild {
        err = check_foreign_keys(db);
        if err.kind return err;
    }
    return exec(db, "COMMIT");
}
