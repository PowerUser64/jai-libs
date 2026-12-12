// Comparing models with a live database, and adding to it what it lacks when you say so. Nothing here runs by itself: a plan
// is a value you look at, apply, or write out as a migration file. It only ever adds: what could lose or change data is for
// a migration that you've read.

#scope_export

// What a [Plan_Step] does.
Plan_Step_Kind :: enum u8 {
    // What [apply_plan] does.
    CREATE_TABLE;
    CREATE_INDEX;
    ADD_COLUMN;

    // What is for a migration. `sql` has the statement.
    RENAME_COLUMN;     // Declared with @renamed_from. Renames are never guessed.
    DROP_COLUMN;       // Loses data.
    CHANGE_INDEX;      // An index of the same name now has other columns.

    // What you have to write. `note` says why.
    REBUILD;           // The table has to be made again and its rows copied: see "Making a table again" in MIGRATIONS.md.
    BLOCKED;           // The model has to say more.
}

// One change in a [Schema_Plan]. Its strings belong to the plan.
Plan_Step :: struct {
    kind: Plan_Step_Kind;
    table: string;
    column: string;
    sql: string;         // Empty for a REBUILD and when BLOCKED.
    note: string;
    loses_data: bool;
}

// What [plan_schema] returns. Release it with [free_plan].
Schema_Plan :: struct {
    steps: [] Plan_Step;
    allocator: Allocator;
    schema: string;    // A digest of the schema it was made from.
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

// Adds what the database lacks: tables, columns and indexes, all in one transaction, or nothing. A plan with anything else in it changes nothing, and
// the error names the first such step: write a migration for it, for which [plan_as_sql] has the text. It refuses to run inside an open transaction.
//
// A plan is for the schema it was made from. If that has changed since, by anyone, or it's another database's, this changes nothing.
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
//     assert(apply_plan(db, plan).kind == .NONE);
//     assert(check_schema(db, Type.[User]).kind == .NONE);
// }
// ```
apply_plan :: (db: $D, plan: Schema_Plan) -> Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    return apply_steps(orm_db(db), plan);
}

// The plan as the text of a migration file, for review and for [migrate]. Where a table has to be made again, or the model has to say more, it has the
// reasons, and a statement that fails until you've written your own in its place. In temporary storage.
plan_as_sql :: (plan: Schema_Plan) -> string {
    b: String_Builder;
    b.allocator = temp;
    for plan.steps if it.kind == .REBUILD {
        append(*b, "-- orm: foreign-keys-off\n");
        break;
    }
    for plan.steps {
        if it.note print_to_builder(*b, "-- %: %\n", it.kind, replace(it.note, "\n", "\n-- ",, temp));
        if it.sql print_to_builder(*b, "%;\n", it.sql);
        else      append(*b, "SELECT this_part_is_yours_to_write;    -- Fails until your own statements are here. See \"Making a table again\" in sqlite's MIGRATIONS.md.\n");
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
    free(plan.schema);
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
    return orm_error(.SCHEMA, tprint("the database differs from the models in % place(s). First: % %. %", plan.steps.count, first.kind, what, ifx first.note then first.note else first.sql));
}

#scope_module

Column_Rename :: struct { from: string; to: string; }

Schema_Model :: struct {
    table: string;
    create_sql: string;     // CREATE TABLE "table".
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

// The view or trigger that a new column of this table could change: one that names the table, and isn't sure not to notice. It would with a `*`, the column's
// name, NATURAL, an insert without the columns' names, and the table in a place that isn't known here, as in `x IN u`. "" if there's none.
who_would_notice :: (db: Sqlite_Db, table: string, column: string) -> string, Sqlite_Error {
    Definition :: struct { name: string; sql: string; }
    definitions, err := query_all(db, Definition, "SELECT type || ' ' || name AS name, sql FROM (SELECT * FROM sqlite_schema UNION ALL SELECT * FROM sqlite_temp_schema) WHERE type IN ('view', 'trigger') AND sql IS NOT NULL ORDER BY type, name",, temp);
    if err.kind return "", err;
    for definition: definitions {
        words := sql_words(definition.sql);
        mentions, notices := false;
        for words {
            // The word before it, and before the schema's name if it has one.
            at := it_index - 1;
            if at >= 1 && words[at] == "." at -= 2;
            before := ifx at >= 0 then words[at] else "";
            after  := ifx it_index + 1 < words.count then words[it_index + 1] else "";
            is :: (word: string, choices: ..string) -> bool { for choices if equal_ignoring_case(word, it) return true; return false; }
            if is(it, table) {
                mentions = true;
                if after != "." && !is(before, "from", "join", "update", "into", "on", ",", "(") notices = true;
                if is(before, "into") && after != "(" notices = true;
            }
            if is(it, column, "natural") notices = true;
            if it == "*" {
                direct := ifx it_index then words[it_index - 1] else "";
                if is(direct, ",", ".", "select", "distinct", "all", "returning") notices = true;
            }
        }
        if mentions && notices return definition.name, .{};
    }
    return "", .{};
}

// The words and signs of some SQL, without comments and without the quotes around names. A text is one word. In temporary storage.
sql_words :: (sql: string) -> [..] string {
    out: [..] string;
    out.allocator = temp;
    i := 0;
    while i < sql.count {
        c := sql[i];
        start := i;
        if c == #char "'" || c == #char "\"" || c == #char "`" || c == #char "[" {
            end := ifx c == #char "[" then #char "]" else c;
            i += 1;
            while i < sql.count && sql[i] != end i += 1;
            array_add(*out, slice(sql, start + 1, i - start - 1));
            i += 1;
        } else if c == #char "-" && i + 1 < sql.count && sql[i + 1] == #char "-" {
            while i < sql.count && sql[i] != #char "\n" i += 1;
        } else if c == #char "/" && i + 1 < sql.count && sql[i + 1] == #char "*" {
            i += 2;
            while i + 1 < sql.count && !(sql[i] == #char "*" && sql[i + 1] == #char "/") i += 1;
            i += 2;
        } else if is_name_byte(c) {
            while i < sql.count && is_name_byte(sql[i]) i += 1;
            array_add(*out, slice(sql, start, i - start));
        } else {
            i += 1;
            if c > #char " " array_add(*out, slice(sql, start, 1));
        }
    }
    return out;
}

// [is_word_character] without the dot.
is_name_byte :: (c: u8) -> bool {
    return c >= 128 || (c != #char "." && is_word_character(c));
}

// Does a member of a unique constraint, in the wanted table, include this column?
in_unique_constraint :: (indexes: [] Live_Index, column: string) -> bool {
    for indexes {
        if it.origin != "u" continue;
        for split(it.columns, ",",, temp) if it == column return true;
    }
    return false;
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
    before, before_error := schema_digest(db);
    if before_error.kind return plan, before_error;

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

    // Tables that no model has: one of them may be a new model's under its old name.
    strangers: [..] string;
    strangers.allocator = temp;
    tables: [] Stored_Sql;
    tables, err = query_all(db, Stored_Sql, "SELECT name AS sql FROM pragma_table_list WHERE schema = 'main' AND type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' AND name <> 'orm_migrations' ORDER BY name",, temp);
    if err.kind return plan, err;
    for tables {
        known := false;
        for model: models if equal_ignoring_case(model.table, it.sql) known = true;
        if !known array_add(*strangers, it.sql);
    }

    for model: models {
        // SQLite would take that one for the table, here and in every statement.
        temporary: int;
        temporary, err = query_value(db, int, "SELECT count(*) FROM sqlite_temp_schema WHERE type IN ('table', 'view') AND name = ? COLLATE NOCASE", model.table);
        if err.kind {
            free_steps(*steps);
            return plan, err;
        }
        if temporary {
            add_step(*steps, .BLOCKED, model.table, "", "", "this connection has a temporary table or view of the same name, which hides it. Drop that one, or plan on another connection");
            continue;
        }
        exists: int;
        exists, err = query_value(db, int, "SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = ?", model.table);
        if err.kind {
            free_steps(*steps);
            return plan, err;
        }
        if !exists {
            note := "";
            if strangers.count note = tprint("a new table, without rows. The database has tables without a model: %. If % is one of them under another name, rename that one instead, as no plan guesses it: ALTER TABLE % RENAME TO %", join(..strangers, ", ",, temp), model.table, sql_name(strangers[0]), sql_name(model.table));
            add_step(*steps, .CREATE_TABLE, model.table, "", model.create_sql, note);
            statements := split(model.index_sql, ";\n",, temp);
            for statements if it {
                // Not with IF NOT EXISTS, which does nothing where another table has an index of that name.
                MAYBE :: "INDEX IF NOT EXISTS ";
                sql := it;
                at := find_index_from_left(sql, MAYBE);
                if at >= 0 && at <= "CREATE UNIQUE ".count sql = tprint("%1INDEX %2", slice(sql, 0, at), slice(sql, at + MAYBE.count, sql.count - at - MAYBE.count));
                add_step(*steps, .CREATE_INDEX, model.table, "", sql, "");
            }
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
    now: string;
    now, err = schema_digest(db);
    if !err.kind && now != before err = orm_error(.SCHEMA, "the schema was changed while this looked at it. Try again");
    if err.kind {
        free_steps(*steps);
        return plan, err;
    }
    plan.steps = steps;
    plan.allocator = context.allocator;
    plan.schema = copy_string(before);
    return plan, .{};
}

// Of all that's in the schema, with this connection's temporary tables, which hide others. As its text: SQLite's own counter is the same in two databases with as many changes.
schema_digest :: (db: Sqlite_Db) -> string, Sqlite_Error {
    text, err := query_value(db, string, "SELECT coalesce(group_concat(type || char(31) || name || char(31) || coalesce(sql, ''), char(30)), '') FROM (SELECT type, name, sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_stat%' UNION ALL SELECT 'temp ' || type, name, sql FROM sqlite_temp_schema ORDER BY 1, 2)",, temp);
    if err.kind return "", err;
    return migration_digest(text), .{};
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
        if !find_live_column(live.columns, rename.from) continue;    // Already done: a note left in the model is fine.
        why := "";
        if find_live_column(live.columns, rename.to) why = "the table has both";
        else if find_live_column(want.columns, rename.from) why = "the model has both";
        for other: model.renames if other.to != rename.to && equal_ignoring_case(other.from, rename.from) why = "another column says the same";
        if why {
            add_step(steps, .BLOCKED, table, rename.to, "", tprint("% is @renamed_from(%), and %, so a plan can't tell which is which. If the rename is done, take the note out. If not, write it in a migration of its own first", rename.to, rename.from, why));
            blocked = true;
            continue;
        }
        array_add(*renames, rename);
    }
    if blocked return .{};
    renamed_to :: (renames: [] Column_Rename, name: string) -> string {
        for renames if equal_ignoring_case(it.from, name) return it.to;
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

    // Foreign keys, compared as whole rows. One of a column that is added comes with it, where SQLite can add that in place: see below.
    kept_keys: [..] Live_Key;
    kept_keys.allocator = temp;
    for key: want.keys {
        added := false;
        for additions if it.name == key.from_ added = true;
        if !added array_add(*kept_keys, key);
    }
    if !same_keys(live.keys, kept_keys, renames, models) array_add(*rebuild_reasons, "its foreign keys change");
    // Copied as they are, its values would be taken for keys of the new one.
    for l: live.keys {
        for w: kept_keys {
            if !equal_ignoring_case(w.from_, renamed_to(renames, l.from_)) || !w.to_.has_value || !l.to_.has_value continue;
            was := after_renames(models, l.table_, l.to_.value);
            if equal_ignoring_case(l.table_, w.table_) && equal_ignoring_case(was, w.to_.value) continue;
            array_add(*rebuild_reasons, tprint("% refers to %.% now, AND ITS VALUES ARE FROM %.%", w.from_, w.table_, w.to_.value, l.table_, was));
        }
    }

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
        user, problem := who_would_notice(db, table, it.name);
        if problem.kind return problem;
        if user {
            add_step(steps, .BLOCKED, table, it.name, "", tprint("the new column % would change what the % means, or stop it. Look at that, and write the migration: ALTER TABLE % ADD COLUMN %", it.name, user, sql_name(table), column_definition_from(model.create_sql, it.name)));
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
        note: String_Builder;
        note.allocator = temp;
        print_to_builder(*note, "%: %", table, join(..rebuild_reasons, "; ",, temp));
        if lost.count print_to_builder(*note, ". The model doesn't have %", join(..lost, ", ",, temp));
        // What hangs on it, and goes with the old table.
        objects: [] Stored_Sql;
        objects, err = query_all(db, Stored_Sql, "SELECT type || ' ' || name AS sql FROM sqlite_schema WHERE tbl_name = ? COLLATE NOCASE AND type IN ('index', 'trigger') AND sql IS NOT NULL ORDER BY type, name", table,, temp);
        if err.kind return err;
        if objects.count append(*note, ". It has");
        for objects print_to_builder(*note, "%1%2", ifx it_index then ", " else " ", it.sql);
        if live.autoincrement append(*note, ". It has AUTOINCREMENT");
        if live.checks - old_checks > want.checks append(*note, ". It has a CHECK that the model doesn't have");
        if live.collations > want.collations append(*note, ". It has a COLLATE");
        if live.generated print_to_builder(*note, ". It has the generated columns %", live.generated);
        print_to_builder(*note, ".\nThe model's table: %", replace(model.create_sql, "\n", " ",, temp));
        if model.index_sql print_to_builder(*note, "\n%", model.index_sql);
        add_step(steps, .REBUILD, table, "", "", trim_right(builder_to_string(*note,, temp), "\n"), loses_data = lost.count > 0);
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

// The name of a column once the renames of its table's model are done. SQLite changes the references to it by itself.
after_renames :: (models: [] Schema_Model, table: string, column: string) -> string {
    for m: models if equal_ignoring_case(m.table, table) for m.renames if equal_ignoring_case(it.from, column) return it.to;
    return column;
}

same_keys :: (live: [] Live_Key, want: [] Live_Key, renames: [] Column_Rename, models: [] Schema_Model) -> bool {
    if live.count != want.count return false;
    for w: want {
        from := w.from_;
        for renames if it.to == from from = it.from;
        found := false;
        for l: live {
            to := l.to_;
            if to.has_value to.value = after_renames(models, l.table_, to.value);
            same_column := to.has_value == w.to_.has_value && (!to.has_value || equal_ignoring_case(to.value, w.to_.value));
            if equal_ignoring_case(l.from_, from) && equal_ignoring_case(l.table_, w.table_) && same_column && l.on_update == w.on_update && l.on_delete == w.on_delete found = true;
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

Stored_Sql :: struct { sql: string; }

is_addition :: (kind: Plan_Step_Kind) -> bool {
    return kind == .CREATE_TABLE || kind == .CREATE_INDEX || kind == .ADD_COLUMN;
}

apply_steps :: (db: Sqlite_Db, plan: Schema_Plan) -> Sqlite_Error {
    for plan.steps if !is_addition(it.kind) {
        place := ifx it.column then tprint("%.%", it.table, it.column) else it.table;
        return orm_error(.CONSTRAINT, tprint("apply_plan only adds, and the plan has % on %: %. Nothing was changed. Write a migration: plan_as_sql(plan) has the text", it.kind, place, ifx it.note then it.note else it.sql));
    }
    if !plan.steps.count return .{};
    if in_transaction(db) return orm_error(.MISUSE, "apply_plan: a transaction is open. A plan runs in its own");

    err := exec(db, "BEGIN IMMEDIATE");
    if err.kind return err;
    defer if in_transaction(db) exec(db, "ROLLBACK");

    // Under the write lock, so nobody changes it any more.
    now: string;
    now, err = schema_digest(db);
    if err.kind return err;
    if now != plan.schema return orm_error(.SCHEMA, "apply_plan: this isn't the schema that the plan was made from. Nothing was changed. Make a new plan, and look at it");

    for plan.steps {
        err = exec(db, it.sql);
        if err.kind {
            out := err;
            out.message = tprint("apply_plan: % on %: %. Nothing was changed (in: %)", it.kind, it.table, err.message, it.sql);
            return out;
        }
    }
    return exec(db, "COMMIT");
}
