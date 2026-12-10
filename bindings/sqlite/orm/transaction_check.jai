// The compile-time check of a `for transaction` body. It reads the body's syntax tree, so it knows only what's written
// there: see "What the check can't see" in the README.

#scope_export

// Says that a failure of this write doesn't matter: `unchecked_write(insert_id(db, row));`. It's the one way past the
// check on a `for transaction` body, and is meant to be easy to find. It gives back the call's first result, which is
// empty if the call failed. Outside a transaction it does nothing.
//
// That result is still yours: a row from [insert] or [upsert] must be kept and freed, so `unchecked_write(insert(db, row));`
// alone doesn't compile. Keep it with `defer free_row(*kept);`, or use [insert_id]. It takes a call with a result, as every
// ORM write has: on a procedure returning nothing it doesn't compile, and isn't needed.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Log :: struct @table(log) { id: s64; @primary_key text: string; }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, Log);
//     err: Sqlite_Error;
//     for transaction(db, *err) {
//         unchecked_write(insert_id(db, Log.{text = "best effort"}));
//     }
//     assert(err.kind == .NONE);
//     assert(count(db, Log) == 1);
// }
// ```
unchecked_write :: (result: $T) -> T {
    return result;
}

#scope_module

Write_Call :: struct {
    name: string;
    error_result: int;    // Which of its results is the error.
}

// Every ORM call that writes, including schema changes. `exec` and friends belong to `sqlite`, and aren't here.
WRITE_CALLS :: Write_Call.[
    .{"insert", 1}, .{"insert_id", 1}, .{"upsert", 1}, .{"insert_or_ignore", 1},
    .{"update_where", 1}, .{"update_all", 1}, .{"delete_where", 1}, .{"delete_all", 1}, .{"migrate", 1},
    .{"insert_many", 0}, .{"update", 0}, .{"delete", 0}, .{"delete_by_id", 0},
    .{"create_table", 0}, .{"create_tables", 0}, .{"apply_plan", 0},
];

// The body being checked, which working out an argument's type needs. It's one `#run` at a time.
check_nodes: [] *Code_Node;

// How a write's error is used, where something can be said about it. A call with no entry sits inside an expression.
Write_Use :: struct {
    call: *Code_Node;
    statement: *Code_Node;
    kind: enum { DROPPED; KEPT; RETURNED; EXCUSED; };
    target: *Code_Node;    // For KEPT: what the error goes into. Null if the names ran out before it.
}

// A variable given a new value.
Assignment :: struct {
    variable: *Code_Declaration;
    statement: *Code_Node;
    name: *Code_Node;
}

check_transaction_body :: (body: Code) {
    _, nodes := compiler_get_nodes(body);
    check_nodes = nodes;

    // The arms of an `ifx` are values, though the tree holds them in blocks.
    value_blocks: [..] *Code_Node;
    for nodes if it.kind == .IF {
        branch := cast(*Code_If) it;
        if branch.if_flags & .IS_IFX {
            array_add(*value_blocks, branch.then_block);
            array_add(*value_blocks, branch.else_block);
        }
    }

    uses: [..] Write_Use;
    assignments: [..] Assignment;
    not_reads: [..] *Code_Node;
    address_taken: [..] *Code_Declaration;

    for nodes {
        if it.kind == {
          case .BLOCK;
            if array_find(value_blocks, it) continue;
            for statement: (cast(*Code_Block) it).statements {
                refuse_if_it_drops_a_row(statement);
                for value: values_of(statement) {
                    if is_write(value) array_add(*uses, .{call = value, statement = statement, kind = .DROPPED});
                }
            }

          case .DECLARATION;
            declaration := cast(*Code_Declaration) it;
            // A compound declaration's own properties have no name, and it is handled below.
            if !declaration.name || !declaration.expression continue;
            if declaration.name == "_" add_if_variable(*not_reads, declaration.expression);
            names: [1] *Code_Node;
            names[0] = it;
            add_binding(*uses, *assignments, *not_reads, declaration.expression, it, names);

          case .COMPOUND_DECLARATION;
            compound := cast(*Code_Compound_Declaration) it;
            add_binding(*uses, *assignments, *not_reads, compound.declaration_properties.expression, it, name_list(compound.comma_separated_assignment));

          case .BINARY_OPERATOR;
            assign := cast(*Code_Binary_Operator) it;
            if assign.operator_type != xx #char "=" || !assign.left continue;
            if is_discard(assign.left) add_if_variable(*not_reads, assign.right);
            if assign.left.kind == .COMMA_SEPARATED_ARGUMENTS {
                add_binding(*uses, *assignments, *not_reads, assign.right, it, name_list(cast(*Code_Comma_Separated_Arguments) assign.left));
            } else {
                names: [1] *Code_Node;
                names[0] = assign.left;
                add_binding(*uses, *assignments, *not_reads, assign.right, it, names);
            }

          case .RETURN;
            for (cast(*Code_Return) it).arguments_unsorted {
                if is_write(it.expression) array_add(*uses, .{call = it.expression, kind = .RETURNED});
            }

          case .PROCEDURE_CALL;
            call := cast(*Code_Procedure_Call) it;
            if callee_name(call) == "unchecked_write" && call.arguments_unsorted.count == 1 {
                array_add(*uses, .{call = call.arguments_unsorted[0].expression, kind = .EXCUSED});
            }

          case .UNARY_OPERATOR;
            unary := cast(*Code_Unary_Operator) it;
            if unary.operator_type == xx #char "*" && unary.subexpression.kind == .IDENT {
                variable := (cast(*Code_Ident) unary.subexpression).resolved_declaration;
                if variable array_add(*address_taken, variable);
            }
        }
    }

    for nodes {
        write, is_one := write_call(it);
        if !is_one continue;
        use: Write_Use;
        found := false;
        for u: uses if u.call == it { use = u; found = true; break; }

        if !found {
            if write.error_result > 0 refuse(it, write, "this uses its value and drops its error.");
            continue;
        }
        if use.kind == .RETURNED || use.kind == .EXCUSED continue;
        if use.kind == .DROPPED refuse(it, write, "nothing looks at its error.");
        if !use.target refuse(it, write, "this keeps its value and drops its error.");
        if is_discard(use.target) refuse(it, write, "`_` throws its error away.");

        variable := variable_of(use.target);
        if !variable continue;    // Stored in a member or an element, which is passing it on.
        if array_find(address_taken, variable) continue;
        check_error_is_read(nodes, assignments, not_reads, it, write, use.statement, variable);
    }
}

check_error_is_read :: (nodes: [] *Code_Node, assignments: [] Assignment, not_reads: [] *Code_Node, call: *Code_Node, write: Write_Call, statement: *Code_Node, variable: *Code_Declaration) {
    declared_inside := array_find(nodes, variable);

    // The error has to be looked at before something replaces it. A later assignment replaces it for certain only from
    // the same block or one around it, not from another arm of an `if`.
    home: *Code_Node;
    for nodes if it.kind == .BLOCK && encloses(it, statement) { home = it; break; }
    replaced_by: *Code_Node;
    for later: assignments {
        if later.variable != variable || !starts_after(later.statement, statement) continue;
        around: *Code_Node;
        for nodes if it.kind == .BLOCK && encloses(it, later.statement) { around = it; break; }
        if around && (around == home || encloses(around, home)) { replaced_by = later.statement; break; }
    }

    // In a loop, the next pass replaces it too, if it's declared outside the loop.
    loop: *Code_Node;
    for nodes {
        if (it.kind != .FOR && it.kind != .WHILE) || !encloses(it, statement) continue;
        if it.kind == .FOR {
            over := (cast(*Code_For) it).iteration_expression;
            if over && over.kind == .PROCEDURE_CALL && callee_name(cast(*Code_Procedure_Call) over) == "transaction" continue;    // Runs once.
        }
        loop = it;
        break;
    }
    if loop && declared_inside && encloses(loop, variable) loop = null;

    read_after, read_in_loop, read_in_defer := false;
    for nodes {
        if it.kind != .IDENT || (cast(*Code_Ident) it).resolved_declaration != variable continue;
        if array_find(not_reads, it) continue;
        if encloses(statement, it) continue;
        deferred := inside_defer(nodes, it);
        if deferred read_in_defer = true;
        if loop && encloses(loop, it) read_in_loop = true;
        if !deferred && starts_after(it, statement) && (!replaced_by || starts_before(it, replaced_by)) read_after = true;
    }

    if loop && !read_in_loop refuse(call, write, tprint("the next pass of the loop replaces its error in `%` before anything looks at it.", variable.name));
    if replaced_by {
        if !read_after refuse(call, write, tprint("its error in `%` is replaced before anything looks at it.", variable.name));
    } else if declared_inside && !read_after && !read_in_loop && !read_in_defer {
        refuse(call, write, tprint("nothing looks at its error in `%`.", variable.name));
    }
}

add_binding :: (uses: *[..] Write_Use, assignments: *[..] Assignment, not_reads: *[..] *Code_Node, value: *Code_Node, statement: *Code_Node, names: [] *Code_Node) {
    for names {
        array_add(not_reads, it);
        variable := variable_of(it);
        if variable array_add(assignments, .{variable, statement, it});
    }
    for one: values_of(value) {
        // `k := update(db, row).kind` keeps the error too, or part of it. `.value` of a write with a value doesn't.
        call := member_root(one);
        write, is_one := write_call(call);
        if !is_one || (call != one && write.error_result > 0) continue;
        target := ifx write.error_result < names.count then names[write.error_result] else null;
        array_add(uses, .{call = call, statement = statement, kind = .KEPT, target = target});
    }
}

// What an expression's value can come from: itself, or each arm of an `ifx`.
values_of :: (node: *Code_Node) -> [] *Code_Node {
    values: [..] *Code_Node;
    add_values_of(*values, node);
    return values;
}

add_values_of :: (values: *[..] *Code_Node, node: *Code_Node) {
    if node && node.kind == .IF && (cast(*Code_If) node).if_flags & .IS_IFX {
        branch := cast(*Code_If) node;
        for (cast(*Code_Block) branch.then_block).statements add_values_of(values, it);
        if branch.else_block for (cast(*Code_Block) branch.else_block).statements add_values_of(values, it);
        return;
    }
    if node array_add(values, node);
}

// What's left of `a.b.c` once the members are gone.
member_root :: (node: *Code_Node) -> *Code_Node {
    while node && node.kind == .BINARY_OPERATOR {
        member := cast(*Code_Binary_Operator) node;
        if member.operator_type != xx #char "." break;
        node = member.left;
    }
    return node;
}

// `_ = e;` and `_ = e.kind;` aren't looks at `e`.
add_if_variable :: (not_reads: *[..] *Code_Node, value: *Code_Node) {
    root := member_root(value);
    if root && root.kind == .IDENT array_add(not_reads, root);
}

refuse_if_it_drops_a_row :: (statement: *Code_Node) {
    if statement.kind != .PROCEDURE_CALL return;
    call := cast(*Code_Procedure_Call) statement;
    if callee_name(call) != "unchecked_write" || call.arguments_unsorted.count != 1 return;
    inner := call.arguments_unsorted[0].expression;
    write, is_one := write_call(inner);
    if is_one && (write.name == "insert" || write.name == "upsert") {
        compiler_report(tprint("`unchecked_write(%1(...))` drops the row `%1` returns, which is yours to free. Keep it, `kept := unchecked_write(%1(...)); defer free_row(*kept);`, or use `insert_id`, which returns no row.", write.name), make_location(inner));
    }
}

name_list :: (list: *Code_Comma_Separated_Arguments) -> [] *Code_Node {
    names := NewArray(list.arguments.count, *Code_Node);
    for list.arguments names[it_index] = it.node;
    return names;
}

is_discard :: (name: *Code_Node) -> bool {
    if name.kind == .IDENT return (cast(*Code_Ident) name).name == "_";
    if name.kind == .DECLARATION return (cast(*Code_Declaration) name).name == "_";
    return false;
}

// The variable a name on the left of an assignment means, if it's a plain variable.
variable_of :: (name: *Code_Node) -> *Code_Declaration {
    if name.kind == .DECLARATION return cast(*Code_Declaration) name;
    if name.kind == .IDENT return (cast(*Code_Ident) name).resolved_declaration;
    return null;
}

is_write :: (node: *Code_Node) -> bool {
    _, yes := write_call(node);
    return yes;
}

// Going by the name alone would refuse a program's own `update(*state, dt)`, and the tree's resolved procedure doesn't
// settle it, being only the first with that name. So the first argument has to be a database. If its type can't be worked
// out, it isn't taken for a write: refusing code that has nothing to do with this is worse than missing one.
write_call :: (node: *Code_Node) -> Write_Call, bool {
    if !node || node.kind != .PROCEDURE_CALL return .{}, false;
    call := cast(*Code_Procedure_Call) node;
    name := callee_name(call);
    if !name return .{}, false;
    for WRITE_CALLS if it.name == name {
        // Every write's first parameter is `db`, so it's the first unnamed argument, or the one named that.
        database: *Code_Node;
        for argument: call.arguments_unsorted {
            if argument.name && argument.name.name == "db" { database = argument.expression; break; }
            if !argument.name && !database database = argument.expression;
        }
        if !database return .{}, false;
        type := type_of_argument(database, 0);
        if type == type_info(Sqlite_Db) || type == type_info(Orm_Database) || type == type_info(*Orm_Database) return it, true;
    }
    return .{}, false;
}

// What a call calls, whatever it's called here: `Module.name`, `short :: name;` or `short :: #bake_arguments name(...)`.
callee_name :: (call: *Code_Procedure_Call) -> string {
    resolved := call.resolved_procedure_expression;
    if resolved && resolved.kind == .PROCEDURE_HEADER return (cast(*Code_Procedure_Header) resolved).name;
    callee := call.procedure_expression;
    while callee && callee.kind == .BINARY_OPERATOR callee = (cast(*Code_Binary_Operator) callee).right;
    if callee && callee.kind == .IDENT {
        ident := cast(*Code_Ident) callee;
        declared := ident.resolved_declaration;
        // A local `short :: update;`, which has no resolved procedure.
        if declared && declared.expression && declared.expression.kind == .IDENT return (cast(*Code_Ident) declared.expression).name;
        return ident.name;
    }
    return "";
}

// The tree holds no type for a variable declared in the body, so this looks where it came from. Null if that doesn't say.
type_of_argument :: (node: *Code_Node, depth: int) -> *Type_Info {
    if !node || depth > 8 return null;
    if node.type return node.type;
    if node.kind == .UNARY_OPERATOR {
        unary := cast(*Code_Unary_Operator) node;
        if unary.operator_type != xx #char "*" return null;
        inner := type_of_argument(unary.subexpression, depth + 1);
        if inner == type_info(Orm_Database) return type_info(*Orm_Database);
        return ifx inner then type_info(void);    // A pointer to something else, which is no database.
    }
    if node.kind != .IDENT return null;
    ident := cast(*Code_Ident) node;
    declared := ident.resolved_declaration;
    if declared {
        if declared.type_inst && declared.type_inst.result return declared.type_inst.result;
        return type_of_argument(declared.expression, depth + 1);
    }

    // A name with no declaration is an iterator: a loop's in the body, or else this block's own.
    for check_nodes {
        if it.kind != .FOR || !encloses(it, node) continue;
        loop := cast(*Code_For) it;
        name := ifx loop.ident_it then loop.ident_it.name else "it";
        if name != ident.name continue;
        over := loop.iteration_expression;
        if over && over.kind == .PROCEDURE_CALL && callee_name(cast(*Code_Procedure_Call) over) == "transaction" return type_info(Sqlite_Db);
        return type_info(void);    // Going over something else, and a list of databases is too rare to work out.
    }
    return type_info(Sqlite_Db);
}

encloses :: (outer: *Code_Node, inner: *Code_Node) -> bool {
    if outer == inner return true;
    if outer.l0 > inner.l0 || (outer.l0 == inner.l0 && outer.c0 > inner.c0) return false;
    return outer.l1 > inner.l1 || (outer.l1 == inner.l1 && outer.c1 >= inner.c1);
}

starts_after :: (node: *Code_Node, earlier: *Code_Node) -> bool {
    return node.l0 > earlier.l1 || (node.l0 == earlier.l1 && node.c0 >= earlier.c1);
}

starts_before :: (node: *Code_Node, later: *Code_Node) -> bool {
    return node.l0 < later.l0 || (node.l0 == later.l0 && node.c0 < later.c0);
}

inside_defer :: (nodes: [] *Code_Node, node: *Code_Node) -> bool {
    for nodes if it.kind == .DEFER && encloses(it, node) return true;
    return false;
}

refuse :: (call: *Code_Node, write: Write_Call, what: string) {
    keep := ifx write.error_result then "value, e" else "e";
    compiler_report(tprint("`%1` in a `for transaction` body: %2 If it fails, the rest still commits. Check it: `%3 := %1(...); if e.kind { err = e; break; }`. If a failure here really doesn't matter, say so: `unchecked_write(%1(...))`.", write.name, what, keep), make_location(call));
}
