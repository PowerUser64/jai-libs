// tree-sitter: incremental parsing. Parse source code into a concrete syntax tree, walk it, run structural queries
// over it, and re-parse quickly after an edit, finding what changed. Grammars for JSON, C, Python and Bash are built
// in, and [language_from_pointer] takes any other compiled grammar (tools/build_grammar.jai makes one).
//
// ```jai
// tree, error := parse(language(.JSON), "{\"answer\": [4, 2]}");
// defer close(*tree);
// assert(error.kind == .NONE);
// root := root_node(*tree);
// pair := named_child(named_child(root, 0), 0);
// assert(kind(pair) == "pair");
// assert(text(child_by_field(pair, "key")) == "\"answer\"");
// assert(named_child_count(child_by_field(pair, "value")) == 2);
// ```
//
// Memory: tree-sitter allocates parsers, trees, cursors and queries with `malloc`, not `context.allocator`, and [close]
// frees them. What this module keeps beside them (a tree's copy of its source, a query's predicates) comes from
// `context.allocator` when they're made, and each procedure returning a string or slice says where it comes from.
//
// Nodes borrow from their tree: a [Ts_Node] records the address of the [Ts_Tree] it came from and lasts until that tree
// is closed or replaced, or moved. Using one after that fails an assertion, saying so, rather than reading freed memory.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "tree-sitter/c";`, which is the module this
// one uses, so `tree.handle` and `node.raw` pass straight to it. Its names are upstream's: `C.ts_node_type`.

#import "Basic";
#import "String";

#scope_module
#load "raw.jai";
#import "File_Utilities";
// libs/uniform of this repository. In a clone, a program needs only bindings/ on its import path, so it's found from here. In a
// package or a copy, it's beside this folder or elsewhere on the import path.
#if #run file_exists(tprint("%../../libs/uniform/module.jai", #filepath)) Uniform :: #import,dir "../../libs/uniform";
else Uniform :: #import "uniform";
Atomics :: #import "Atomics";

trees_parsed: u64; // For Ts_Tree.serial
#scope_export

// ---- Errors -----------------------------------------------------------------------------------------------------

// What went wrong, for callers who branch on it.
Ts_Error_Kind :: enum u8 {
    NONE;
    NOT_OPEN; // A zero or closed parser, tree, query or language
    INVALID_ARGUMENT; // Something this module checked before calling tree-sitter: a closed old tree, a huge source
    LANGUAGE_VERSION; // A grammar built for an ABI this runtime doesn't support
    PARSE_FAILED; // tree-sitter returned no tree
    QUERY_SYNTAX; // The query isn't well formed: `offset` is where
    QUERY_NODE_TYPE; // The query names a node kind the grammar doesn't have
    QUERY_FIELD; // The query names a field the grammar doesn't have
    QUERY_CAPTURE; // A predicate names a capture the pattern doesn't have
    QUERY_STRUCTURE; // The pattern can't match: its nodes can't appear in that arrangement
    QUERY_LANGUAGE; // The language can't be used for queries
    QUERY_PREDICATE; // A predicate this module doesn't evaluate, or one with the wrong arguments or a bad regex
}

// An error from this module. `kind` is what to branch on. `offset` is the byte offset in the query source for query
// errors, and 0 otherwise. `message` is in temporary storage, or static. Errors never need freeing.
Ts_Error :: struct {
    kind: Ts_Error_Kind;
    offset: int;
    message: string;
}

// The error as one line, in temporary storage: "no error", or "QUERY_NODE_TYPE: tree-sitter.compile_query: ...".
//
// ```jai
// assert(error_text(Ts_Error.{}) == "no error");
// _, error := compile_query(language(.JSON), "(nope)");
// assert(error_text(error) == "QUERY_NODE_TYPE: tree-sitter.compile_query: unknown node type `nope` at line 1, column 2 (offset 1)");
// ```
error_text :: (error: Ts_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// ---- Positions --------------------------------------------------------------------------------------------------

// A position in source text: `row` counts lines from 0, and `column` counts bytes from the start of the line, from 0.
// Columns are bytes, not characters: "é" is two.
Ts_Point :: struct {
    row: int;
    column: int;
}

// A stretch of source text, as byte offsets (`end_byte` is one past the last byte) and as points.
Ts_Range :: struct {
    start_byte: int;
    end_byte: int;
    start_point: Ts_Point;
    end_point: Ts_Point;
}

// Points and ranges compare field by field.
operator == :: (a: Ts_Point, b: Ts_Point) -> bool {
    return a.row == b.row && a.column == b.column;
}

operator == :: (a: Ts_Range, b: Ts_Range) -> bool {
    return a.start_byte == b.start_byte && a.end_byte == b.end_byte && a.start_point == b.start_point && a.end_point == b.end_point;
}

// One change to a text, for [edit] before re-parsing: the bytes from `start_byte` to `old_end_byte` were replaced by
// ones ending at `new_end_byte`, and the points are the same positions. [edit_text] fills one in for you.
Ts_Input_Edit :: struct {
    start_byte: int;
    old_end_byte: int;
    new_end_byte: int;
    start_point: Ts_Point;
    old_end_point: Ts_Point;
    new_end_point: Ts_Point;
}

// The point at `byte` in `source`: lines end at "\n", and the column counts bytes. A `byte` past the end counts as the end.
//
// ```jai
// assert(point_at("ab\ncd", 4) == Ts_Point.{ row = 1, column = 1 });
// ```
point_at :: (source: string, byte: int) -> Ts_Point {
    point: Ts_Point;
    end := clamp(byte, 0, source.count);
    for i: 0..end - 1 {
        if source[i] == #char "\n" {
            point.row += 1;
            point.column = 0;
        } else {
            point.column += 1;
        }
    }
    return point;
} @UseResult

// Replaces the bytes from `start_byte` to `old_end_byte` of `source` with `new_text`, and describes the change for
// [edit]. The new source comes from `context.allocator`: free it when you're done, and after any tree parsed from it.
// Out-of-range offsets are clamped to the source.
//
// ```jai
// new_source, change := edit_text("[1, 2]", 4, 5, "30");
// defer free(new_source);
// assert(new_source == "[1, 30]");
// assert(change.start_byte == 4 && change.old_end_byte == 5 && change.new_end_byte == 6);
// assert(change.new_end_point == Ts_Point.{ 0, 6 });
// ```
edit_text :: (source: string, start_byte: int, old_end_byte: int, new_text: string) -> new_source: string, edit: Ts_Input_Edit {
    start := clamp(start_byte, 0, source.count);
    old_end := clamp(old_end_byte, start, source.count);
    result := alloc_string(source.count - (old_end - start) + new_text.count);
    memcpy(result.data, source.data, start);
    memcpy(result.data + start, new_text.data, new_text.count);
    memcpy(result.data + start + new_text.count, source.data + old_end, source.count - old_end);
    e: Ts_Input_Edit;
    e.start_byte = start;
    e.old_end_byte = old_end;
    e.new_end_byte = start + new_text.count;
    e.start_point = point_at(source, start);
    e.old_end_point = point_at(source, old_end);
    e.new_end_point = point_at(result, e.new_end_byte);
    return result, e;
}

// ---- Languages --------------------------------------------------------------------------------------------------

// The grammars built into this binding's archive.
Ts_Grammar :: enum u8 {
    JSON; // tree-sitter-json
    C; // tree-sitter-c
    PYTHON; // tree-sitter-python
    BASH; // tree-sitter-bash
}

// A grammar, from [language] or [language_from_pointer]. Languages are static: they never need closing, and copies are
// free. The zero value is no language, and gives `.NOT_OPEN` errors.
Ts_Language :: struct {
    handle: *C.TSLanguage;
}

// One of the bundled grammars. The grammar is chosen at compile time, so a program links only the grammars it names.
//
// ```jai
// assert(language_name(language(.PYTHON)) == "python");
// ```
language :: ($grammar: Ts_Grammar) -> Ts_Language {
    #if grammar == .JSON return .{ C.tree_sitter_json() };
    else #if grammar == .C return .{ C.tree_sitter_c() };
    else #if grammar == .PYTHON return .{ C.tree_sitter_python() };
    else #if grammar == .BASH return .{ C.tree_sitter_bash() };
    else #assert false "tree-sitter.language: no such bundled grammar";
} @UseResult

// A grammar compiled separately: `pointer` is what its `tree_sitter_<name>()` function returns. Fails with
// `.LANGUAGE_VERSION` if it was generated for an ABI this runtime can't use, and `.NOT_OPEN` for null.
//
// ```jai,no_run
// jai_grammar :: #library,no_dll "grammars/linux-x64/libtree-sitter-jai"; // from tools/build_grammar.jai
// tree_sitter_jai :: () -> *void #c_call #foreign jai_grammar;
// jai, error := language_from_pointer(tree_sitter_jai());
// ```
language_from_pointer :: (pointer: *void) -> Ts_Language, Ts_Error {
    if !pointer return .{}, not_open("language_from_pointer", "a null language");
    language := Ts_Language.{ cast(*C.TSLanguage) pointer };
    version := abi_version(language);
    if version < C.TREE_SITTER_MIN_COMPATIBLE_LANGUAGE_VERSION || version > C.TREE_SITTER_LANGUAGE_VERSION {
        return .{}, .{ .LANGUAGE_VERSION, 0, tprint("tree-sitter.language_from_pointer: the grammar has ABI version %, and this runtime takes % to %", version, C.TREE_SITTER_MIN_COMPATIBLE_LANGUAGE_VERSION, C.TREE_SITTER_LANGUAGE_VERSION) };
    }
    return language, .{};
}

// The grammar's name, such as "json", static. Empty for a zero language, or one generated before ABI 15, which didn't
// record it.
language_name :: (language: Ts_Language) -> string {
    if !language.handle return "";
    return to_string(C.ts_language_name(language.handle));
} @UseResult

// The ABI version the grammar was generated for: tree-sitter 0.25 and later generate 15. 0 for a zero language.
abi_version :: (language: Ts_Language) -> int {
    if !language.handle return 0;
    return C.ts_language_abi_version(language.handle);
} @UseResult

// How many node kinds the grammar has, named and anonymous. Their ids run from 0 to this less one: see [kind_name].
kind_count :: (language: Ts_Language) -> int {
    if !language.handle return 0;
    return C.ts_language_symbol_count(language.handle);
} @UseResult

// The name of node kind `id`, static, as [kind] gives it for a node. Empty for an id out of range.
kind_name :: (language: Ts_Language, id: int) -> string {
    if !language.handle || id < 0 || id >= kind_count(language) return "";
    return to_string(C.ts_language_symbol_name(language.handle, cast(u16) id));
} @UseResult

// The id of the node kind called `name`, named or not, as [kind_id] gives it for a node; 0 if there's none.
kind_id :: (language: Ts_Language, name: string, named := true) -> int {
    if !language.handle return 0;
    return C.ts_language_symbol_for_name(language.handle, name.data, cast(u32) name.count, named);
} @UseResult

// The names of the grammar's fields, such as "key" and "value" for JSON, in id order. The slice comes from
// `context.allocator`, and the names are static.
//
// ```jai
// fields := field_names(language(.JSON));
// defer array_free(fields);
// assert(fields.count == 2 && fields[0] == "key" && fields[1] == "value");
// ```
field_names :: (language: Ts_Language) -> [] string {
    if !language.handle return .[];
    count := cast(int) C.ts_language_field_count(language.handle);
    names := NewArray(count, string);
    for 1..count names[it - 1] = to_string(C.ts_language_field_name_for_id(language.handle, cast(u16) it));
    return names;
}

// ---- Parsers ----------------------------------------------------------------------------------------------------

// Turns source text into a [Ts_Tree]. Make one with [make_parser], [parse] with it as often as you like, and [close]
// it. A parser keeps buffers between parses, so reusing one is faster than making many.
//
// A zero or closed parser gives `.NOT_OPEN` errors. Don't share one between threads; separate parsers may run on
// separate threads.
Ts_Parser :: struct {
    handle: *C.TSParser;
    language: Ts_Language;
}

// Makes a parser for `language`. Pair it with [close], which is safe even when this fails.
//
// ```jai
// parser, error := make_parser(language(.C));
// defer close(*parser);
// assert(error.kind == .NONE);
// ```
make_parser :: (language: Ts_Language) -> Ts_Parser, Ts_Error {
    if !language.handle return .{}, not_open("make_parser", "a zero language");
    p: Ts_Parser;
    p.handle = C.ts_parser_new();
    error := set_language(*p, language);
    if error.kind {
        close(*p);
        return .{}, error;
    }
    return p, .{};
} @Opens

// Switches the parser to another grammar. Fails with `.LANGUAGE_VERSION` if this runtime can't use it.
set_language :: (parser: *Ts_Parser, language: Ts_Language) -> Ts_Error {
    if !parser.handle return not_open("set_language", "a zero or closed parser");
    if !language.handle return not_open("set_language", "a zero language");
    if !C.ts_parser_set_language(parser.handle, language.handle) {
        return .{ .LANGUAGE_VERSION, 0, tprint("tree-sitter.set_language: the grammar has ABI version %, and this runtime takes % to %", abi_version(language), C.TREE_SITTER_MIN_COMPATIBLE_LANGUAGE_VERSION, C.TREE_SITTER_LANGUAGE_VERSION) };
    }
    parser.language = language;
    return .{};
}

// Frees the parser and zeroes it. Safe twice, and on a zero or failed value. Trees it made stay valid.
close :: (parser: *Ts_Parser) {
    if parser.handle C.ts_parser_delete(parser.handle);
    parser.* = .{};
}

// Parses UTF-8 `source` into a tree, which keeps its own copy of the text, from `context.allocator`. Pair it with
// [close].
//
// To re-parse after a change, [edit] the old tree with the change, then pass it as `old`: tree-sitter reuses what
// didn't change, and [changed_ranges] says what did. `old` stays yours to close. A zero `old` counts as none.
//
// Syntax errors don't make it fail: they become `ERROR` and `MISSING` nodes, and [has_error] on the root says so.
//
// ```jai
// parser := make_parser(language(.PYTHON));
// defer close(*parser);
// tree, error := parse(*parser, "x = 1\n");
// defer close(*tree);
// assert(error.kind == .NONE && !has_error(root_node(*tree)));
// assert(to_sexp(*tree) == "(module (expression_statement (assignment left: (identifier) right: (integer))))");
// ```
parse :: (parser: *Ts_Parser, source: string, old: *Ts_Tree = null) -> Ts_Tree, Ts_Error {
    if !parser.handle || !parser.language.handle return .{}, not_open("parse", "a zero or closed parser");
    if source.count > 0xFFFF_FFFF {
        return .{}, .{ .INVALID_ARGUMENT, 0, tprint("tree-sitter.parse: % bytes is more than tree-sitter's limit of 4 GiB", source.count) };
    }
    old_handle: *C.TSTree;
    if old old_handle = old.handle;
    handle := C.ts_parser_parse_string(parser.handle, old_handle, source.data, cast(u32) source.count);
    if !handle return .{}, .{ .PARSE_FAILED, 0, "tree-sitter.parse: tree-sitter returned no tree" };
    tree: Ts_Tree;
    tree.handle = handle;
    tree.language = parser.language;
    tree.allocator = context.allocator;
    tree.source = copy_string(source);
    tree.serial = Atomics.atomic_add(*trees_parsed, 1) + 1;
    return tree, .{};
} @Opens

// Parses `source` with a parser made for the purpose and closed again: the one-off form of [parse].
//
// ```jai
// tree, error := parse(language(.C), "int x;");
// defer close(*tree);
// assert(to_sexp(*tree) == "(translation_unit (declaration type: (primitive_type) declarator: (identifier)))");
// ```
parse :: (language: Ts_Language, source: string) -> Ts_Tree, Ts_Error {
    parser, error := make_parser(language);
    defer close(*parser);
    if error.kind return .{}, error;
    result, the_error := parse(*parser, source);
    return result, the_error;
} @Opens

// ---- Trees ------------------------------------------------------------------------------------------------------

// A syntax tree, from [parse]. [root_node] gives its top node. It keeps a copy of the source it was parsed from, so [text]
// works on its nodes. Close it with [close].
//
// Nodes record this struct's address: take them from the variable you'll keep the tree in, and don't move, copy over
// or close it while you use them. A zero or closed tree gives null nodes and `.NOT_OPEN` errors.
Ts_Tree :: struct {
    handle: *C.TSTree;
    language: Ts_Language;
    source: string; // The text it was parsed from: this tree's own copy
    allocator: Allocator;
    serial: u64; // Different for every tree parsed, so that nodes can tell when theirs was replaced
}

// Frees the tree and its copy of the source, and zeroes it. Safe twice, and on a zero or failed value. Its nodes are
// unusable afterwards.
close :: (tree: *Ts_Tree) {
    if tree.handle {
        C.ts_tree_delete(tree.handle);
        push_allocator(tree.allocator);
        free(tree.source);
    }
    tree.* = .{};
}

// The tree's top node, which spans the whole source. A null node for a zero or closed tree.
root_node :: (tree: *Ts_Tree) -> Ts_Node {
    if !tree.handle return .{};
    return .{ C.ts_tree_root_node(tree.handle), tree, tree.serial };
} @UseResult

// Tells the tree about a change to its source, before re-parsing with it as `old`. Its nodes' positions shift to match;
// the source it keeps does not, so [text] on its nodes is unreliable until the re-parse.
edit :: (tree: *Ts_Tree, change: Ts_Input_Edit) -> Ts_Error {
    if !tree.handle return not_open("edit", "a zero or closed tree");
    e := to_c(change);
    C.ts_tree_edit(tree.handle, *e);
    return .{};
}

// The ranges whose syntax differs between `old`, an edited tree, and `new`, re-parsed from it: where nodes were added,
// removed or changed kind. A changed token alone isn't a changed range when the structure around it is the same. The
// slice comes from `context.allocator`.
//
// ```jai
// parser := make_parser(language(.JSON));
// defer close(*parser);
// old := parse(*parser, "[1, 2]");
// defer close(*old);
// source, change := edit_text(old.source, 4, 5, "\"two\"");
// defer free(source);
// edit(*old, change);
// new := parse(*parser, source, *old);
// defer close(*new);
// ranges := changed_ranges(*old, *new);
// defer array_free(ranges);
// assert(ranges.count == 1 && ranges[0].start_byte == 4 && ranges[0].end_byte == 9); // the number became a string
// ```
changed_ranges :: (old: *Ts_Tree, new: *Ts_Tree) -> [] Ts_Range, Ts_Error {
    if !old.handle || !new.handle return .[], not_open("changed_ranges", "a zero or closed tree");
    count: u32;
    raw := C.ts_tree_get_changed_ranges(old.handle, new.handle, *count);
    defer if raw C.ts_current_free(raw);
    result := NewArray(count, Ts_Range);
    for *result it.* = from_c(raw[it_index]);
    return result, .{};
}

// The whole tree as an S-expression, as [to_sexp] gives it for the root. From `context.allocator`.
to_sexp :: (tree: *Ts_Tree) -> string {
    return to_sexp(root_node(tree));
}

// ---- Nodes ------------------------------------------------------------------------------------------------------

// One node of a tree: a span of source with a kind, such as `pair` or `"{"`. Nodes are small values, made on demand,
// and need no freeing. They last as long as their [Ts_Tree] stays where it was: see that type.
//
// A null node, the zero value or what [child] and the like give when there's no such node, gives empty and zero
// answers. [is_null] tells them apart.
Ts_Node :: struct {
    raw: C.TSNode;
    tree: *Ts_Tree;
    serial: u64; // The tree's, to tell it from a later tree at the same address
}

// True for a zero node, or one standing for "no such node".
is_null :: (node: Ts_Node) -> bool {
    return node.raw.id == null;
} @UseResult

// The node's kind: a grammar rule's name such as "pair" for a named node, or the token itself, such as "{", for an
// anonymous one. "ERROR" for a syntax error. Static: it lasts as long as the language. Empty for a null node.
kind :: (node: Ts_Node) -> string {
    if !usable(node, "kind") return "";
    return to_string(C.ts_node_type(node.raw));
} @UseResult

// The node kind's numeric id in its language: see [kind_name] and [kind_id] for a [Ts_Language].
kind_id :: (node: Ts_Node) -> int {
    if !usable(node, "kind_id") return 0;
    return C.ts_node_symbol(node.raw);
} @UseResult

// True for a node from a named rule, false for an anonymous token such as "," or a keyword.
is_named :: (node: Ts_Node) -> bool {
    if !usable(node, "is_named") return false;
    return C.ts_node_is_named(node.raw);
} @UseResult

// True for a node the parser inserted, with no text, to recover from a syntax error. It prints as `(MISSING ...)`.
is_missing :: (node: Ts_Node) -> bool {
    if !usable(node, "is_missing") return false;
    return C.ts_node_is_missing(node.raw);
} @UseResult

// True for an extra, such as a comment, which the grammar allows anywhere.
is_extra :: (node: Ts_Node) -> bool {
    if !usable(node, "is_extra") return false;
    return C.ts_node_is_extra(node.raw);
} @UseResult

// True for an `ERROR` node: text the parser couldn't fit to the grammar.
is_error :: (node: Ts_Node) -> bool {
    if !usable(node, "is_error") return false;
    return C.ts_node_is_error(node.raw);
} @UseResult

// True if the node is, or contains, an `ERROR` or `MISSING` node.
has_error :: (node: Ts_Node) -> bool {
    if !usable(node, "has_error") return false;
    return C.ts_node_has_error(node.raw);
} @UseResult

// The byte offset where the node starts.
start_byte :: (node: Ts_Node) -> int {
    if !usable(node, "start_byte") return 0;
    return C.ts_node_start_byte(node.raw);
} @UseResult

// The byte offset one past the node's end.
end_byte :: (node: Ts_Node) -> int {
    if !usable(node, "end_byte") return 0;
    return C.ts_node_end_byte(node.raw);
} @UseResult

// Where the node starts, as a row and a byte column.
start_point :: (node: Ts_Node) -> Ts_Point {
    if !usable(node, "start_point") return .{};
    return from_c(C.ts_node_start_point(node.raw));
} @UseResult

// Where the node ends, as a row and a byte column, one past its last byte.
end_point :: (node: Ts_Node) -> Ts_Point {
    if !usable(node, "end_point") return .{};
    return from_c(C.ts_node_end_point(node.raw));
} @UseResult

// The node's byte and point range.
//
// ```jai
// tree := parse(language(.JSON), "[\n  \"é\"\n]");
// defer close(*tree);
// s := named_child(named_child(root_node(*tree), 0), 0);
// assert(range(s) == Ts_Range.{ start_byte = 4, end_byte = 8, start_point = .{ 1, 2 }, end_point = .{ 1, 6 } });
// ```
range :: (node: Ts_Node) -> Ts_Range {
    if !usable(node, "range") return .{};
    return .{ start_byte(node), end_byte(node), start_point(node), end_point(node) };
} @UseResult

// The node's text: a view into its tree's copy of the source, which lasts as long as the tree. Empty for a null node.
// After [edit], and before re-parsing, the edited tree's nodes may no longer line up with it.
text :: (node: Ts_Node) -> string {
    if !usable(node, "text") return "";
    start := start_byte(node);
    end := min(end_byte(node), node.tree.source.count);
    if start >= end return "";
    return slice(node.tree.source, start, end - start);
} @UseResult

// The node's text in `source`, for a tree parsed from text you still have, or edited since.
text :: (node: Ts_Node, source: string) -> string {
    if !usable(node, "text") return "";
    start := min(start_byte(node), source.count);
    end := min(end_byte(node), source.count);
    return slice(source, start, end - start);
} @UseResult

// The node and what's under it as an S-expression, with field names and only named nodes, as tree-sitter prints it:
// `(pair key: (string (string_content)) value: (number))`. From `context.allocator`; empty for a null node.
to_sexp :: (node: Ts_Node) -> string {
    if !usable(node, "to_sexp") return "";
    raw := C.ts_node_string(node.raw);
    if !raw return "";
    defer C.ts_current_free(raw);
    return copy_string(to_string(raw));
}

// A short description for printing, in temporary storage: `pair 0:1-0:13`, with rows and columns from 0.
describe :: (node: Ts_Node) -> string {
    if !usable(node, "describe") return "(null node)";
    s := start_point(node);
    e := end_point(node);
    return tprint("% %:%-%:%", kind(node), s.row, s.column, e.row, e.column);
} @UseResult

// True if `a` and `b` are the same node of the same tree.
same_node :: (a: Ts_Node, b: Ts_Node) -> bool {
    if is_null(a) || is_null(b) return is_null(a) && is_null(b);
    return C.ts_node_eq(a.raw, b.raw);
} @UseResult

// How many children the node has, named and anonymous.
child_count :: (node: Ts_Node) -> int {
    if !usable(node, "child_count") return 0;
    return C.ts_node_child_count(node.raw);
} @UseResult

// How many named children the node has.
named_child_count :: (node: Ts_Node) -> int {
    if !usable(node, "named_child_count") return 0;
    return C.ts_node_named_child_count(node.raw);
} @UseResult

// Child `index`, counting anonymous ones, or a null node if there's none. [children] is quicker for going through them all.
child :: (node: Ts_Node, index: int) -> Ts_Node {
    if !usable(node, "child") || index < 0 || index > 0xFFFF_FFFF return .{};
    return wrap(node, C.ts_node_child(node.raw, cast(u32) index));
} @UseResult

// Named child `index`, skipping anonymous ones, or a null node if there's none.
named_child :: (node: Ts_Node, index: int) -> Ts_Node {
    if !usable(node, "named_child") || index < 0 || index > 0xFFFF_FFFF return .{};
    return wrap(node, C.ts_node_named_child(node.raw, cast(u32) index));
} @UseResult

// The child in field `field`, such as "key" in a JSON pair, or a null node if there's none.
child_by_field :: (node: Ts_Node, field: string) -> Ts_Node {
    if !usable(node, "child_by_field") return .{};
    return wrap(node, C.ts_node_child_by_field_name(node.raw, field.data, cast(u32) field.count));
} @UseResult

// The field name of child `index`, counting anonymous children, static, or empty if it's in no field.
field_name_for_child :: (node: Ts_Node, index: int) -> string {
    if !usable(node, "field_name_for_child") || index < 0 || index > 0xFFFF_FFFF return "";
    return to_string(C.ts_node_field_name_for_child(node.raw, cast(u32) index));
} @UseResult

// The field name of named child `index`, static, or empty if it's in no field.
field_name_for_named_child :: (node: Ts_Node, index: int) -> string {
    if !usable(node, "field_name_for_named_child") || index < 0 || index > 0xFFFF_FFFF return "";
    return to_string(C.ts_node_field_name_for_named_child(node.raw, cast(u32) index));
} @UseResult

// The node's parent, or a null node for the root.
parent :: (node: Ts_Node) -> Ts_Node {
    if !usable(node, "parent") return .{};
    return wrap(node, C.ts_node_parent(node.raw));
} @UseResult

// The next sibling, named or not, or a null node.
next_sibling :: (node: Ts_Node) -> Ts_Node {
    if !usable(node, "next_sibling") return .{};
    return wrap(node, C.ts_node_next_sibling(node.raw));
} @UseResult

// The previous sibling, named or not, or a null node.
prev_sibling :: (node: Ts_Node) -> Ts_Node {
    if !usable(node, "prev_sibling") return .{};
    return wrap(node, C.ts_node_prev_sibling(node.raw));
} @UseResult

// The next named sibling, or a null node.
next_named_sibling :: (node: Ts_Node) -> Ts_Node {
    if !usable(node, "next_named_sibling") return .{};
    return wrap(node, C.ts_node_next_named_sibling(node.raw));
} @UseResult

// The previous named sibling, or a null node.
prev_named_sibling :: (node: Ts_Node) -> Ts_Node {
    if !usable(node, "prev_named_sibling") return .{};
    return wrap(node, C.ts_node_prev_named_sibling(node.raw));
} @UseResult

// The smallest node under `node` spanning the bytes from `start` to `end`, named or not.
//
// ```jai
// tree := parse(language(.JSON), "{\"a\": 10}");
// defer close(*tree);
// assert(kind(descendant_for_bytes(root_node(*tree), 6, 7)) == "number");
// assert(kind(descendant_for_bytes(root_node(*tree), 0, 1)) == "{");
// ```
descendant_for_bytes :: (node: Ts_Node, start: int, end: int) -> Ts_Node {
    if !usable(node, "descendant_for_bytes") || start < 0 || end < start || end > 0xFFFF_FFFF return .{};
    return wrap(node, C.ts_node_descendant_for_byte_range(node.raw, cast(u32) start, cast(u32) end));
} @UseResult

// The smallest named node under `node` spanning the bytes from `start` to `end`.
named_descendant_for_bytes :: (node: Ts_Node, start: int, end: int) -> Ts_Node {
    if !usable(node, "named_descendant_for_bytes") || start < 0 || end < start || end > 0xFFFF_FFFF return .{};
    return wrap(node, C.ts_node_named_descendant_for_byte_range(node.raw, cast(u32) start, cast(u32) end));
} @UseResult

// The smallest node under `node` spanning the points from `start` to `end`, named or not.
descendant_for_points :: (node: Ts_Node, start: Ts_Point, end: Ts_Point) -> Ts_Node {
    if !usable(node, "descendant_for_points") return .{};
    return wrap(node, C.ts_node_descendant_for_point_range(node.raw, to_c(start), to_c(end)));
} @UseResult

// The node's children, for `for`: `for child: children(node)`, with `it_index` the child's index for
// [field_name_for_child]. `named_only` skips anonymous ones; [named_children] says it shorter. `it` is a [Ts_Node].
//
// ```jai
// tree := parse(language(.JSON), "[1, true, null]");
// defer close(*tree);
// array := named_child(root_node(*tree), 0);
// kinds: [..] string;
// defer array_free(kinds);
// for children(array) array_add(*kinds, kind(it));
// assert(kinds.count == 7 && kinds[0] == "[" && kinds[3] == "true" && kinds[6] == "]");
// named := 0;
// for named_children(array) named += 1;
// assert(named == 3);
// ```
children :: (node: Ts_Node, named_only := false) -> Ts_Children {
    return .{ node, named_only };
} @UseResult

// The node's named children, for `for`: see [children].
named_children :: (node: Ts_Node) -> Ts_Children {
    return .{ node, true };
} @UseResult

// What [children] and [named_children] return, for `for`.
Ts_Children :: struct {
    node: Ts_Node;
    named_only: bool;
}

for_expansion :: (list: Ts_Children, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "tree-sitter.children: this goes forward, by value";
    it_index := -1;
    it: Ts_Node;
    parent := list.node;
    if usable(parent, "children") {
        cursor := C.ts_tree_cursor_new(parent.raw);
        defer C.ts_tree_cursor_delete(*cursor);
        more := C.ts_tree_cursor_goto_first_child(*cursor);
        position := -1;
        named_position := -1;
        first := true;
        while more {
            if !first more = C.ts_tree_cursor_goto_next_sibling(*cursor);
            first = false;
            if !more break;
            raw := C.ts_tree_cursor_current_node(*cursor);
            position += 1;
            if C.ts_node_is_named(raw) named_position += 1;
            else if list.named_only continue;
            it_index = ifx list.named_only then named_position else position;
            it = .{ raw, parent.tree, parent.serial };
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// Every node under `node` and `node` itself, parents before children, for `for`: `for step: walk(node)`. `it` is a
// [Ts_Walk_Step], giving the node, its depth below `node` and its field name.
//
// ```jai
// tree := parse(language(.JSON), "{\"a\": [1]}");
// defer close(*tree);
// lines: [..] string;
// defer array_free(lines);
// for walk(root_node(*tree)) if is_named(it.node) array_add(*lines, tprint("%:%:%", it.depth, it.field, kind(it.node)));
// assert(lines.count == 7);
// assert(lines[2] == "2::pair" && lines[3] == "3:key:string" && lines[5] == "3:value:array" && lines[6] == "4::number");
// ```
walk :: (node: Ts_Node) -> Ts_Walk {
    return .{ node };
} @UseResult

// What [walk] returns, for `for`.
Ts_Walk :: struct {
    node: Ts_Node;
}

// One stop of a [walk]: the node, how far below the walk's start it is, and its field name, static, or "".
Ts_Walk_Step :: struct {
    node: Ts_Node;
    depth: int;
    field: string;
}

for_expansion :: (w: Ts_Walk, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "tree-sitter.walk: this goes forward, by value";
    it_index := -1;
    it: Ts_Walk_Step;
    start := w.node;
    if usable(start, "walk") {
        cursor := C.ts_tree_cursor_new(start.raw);
        defer C.ts_tree_cursor_delete(*cursor);
        depth := 0;
        first := true;
        while true {
            if !first {
                if C.ts_tree_cursor_goto_first_child(*cursor) {
                    depth += 1;
                } else {
                    done := false;
                    while !C.ts_tree_cursor_goto_next_sibling(*cursor) {
                        if depth == 0 || !C.ts_tree_cursor_goto_parent(*cursor) {
                            done = true;
                            break;
                        }
                        depth -= 1;
                    }
                    if done || depth == 0 break;
                }
            }
            first = false;
            it_index += 1;
            it = .{ .{ C.ts_tree_cursor_current_node(*cursor), start.tree, start.serial }, depth, to_string(C.ts_tree_cursor_current_field_name(*cursor)) };
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// ---- Tree cursors -----------------------------------------------------------------------------------------------

// A cursor for walking a tree by hand, quicker than following [parent] and [next_sibling]. Make one with
// [make_tree_cursor], move it with [goto_first_child], [goto_next_sibling] and [goto_parent], read it with
// [current_node], [current_field_name] and [current_depth], and [close] it. It can't move above the node it started at.
// [walk] does the usual walk for you.
Ts_Tree_Cursor :: struct {
    raw: C.TSTreeCursor;
    tree: *Ts_Tree;
    serial: u64;
}

// A cursor at `node`. Pair it with [close], which is safe even for a null node, which gives a cursor that can't move.
//
// ```jai
// tree := parse(language(.JSON), "[1, 2]");
// defer close(*tree);
// cursor := make_tree_cursor(root_node(*tree));
// defer close(*cursor);
// assert(goto_first_child(*cursor) && kind(current_node(cursor)) == "array");
// assert(goto_first_child(*cursor) && goto_next_sibling(*cursor) && text(current_node(cursor)) == "1");
// assert(current_depth(cursor) == 2 && goto_parent(*cursor) && goto_parent(*cursor) && !goto_parent(*cursor));
// ```
make_tree_cursor :: (node: Ts_Node) -> Ts_Tree_Cursor {
    if !usable(node, "make_tree_cursor") return .{};
    return .{ C.ts_tree_cursor_new(node.raw), node.tree, node.serial };
} @Opens

// Frees the cursor and zeroes it. Safe twice, and on a zero value.
close :: (cursor: *Ts_Tree_Cursor) {
    if cursor.tree C.ts_tree_cursor_delete(*cursor.raw);
    cursor.* = .{};
}

// Moves to the first child. False, without moving, if there's none.
goto_first_child :: (cursor: *Ts_Tree_Cursor) -> bool {
    if !cursor_usable(cursor, "goto_first_child") return false;
    return C.ts_tree_cursor_goto_first_child(*cursor.raw);
}

// Moves to the next sibling. False, without moving, if there's none.
goto_next_sibling :: (cursor: *Ts_Tree_Cursor) -> bool {
    if !cursor_usable(cursor, "goto_next_sibling") return false;
    return C.ts_tree_cursor_goto_next_sibling(*cursor.raw);
}

// Moves to the parent. False, without moving, at the node the cursor started at.
goto_parent :: (cursor: *Ts_Tree_Cursor) -> bool {
    if !cursor_usable(cursor, "goto_parent") return false;
    return C.ts_tree_cursor_goto_parent(*cursor.raw);
}

// The node the cursor is at.
current_node :: (cursor: Ts_Tree_Cursor) -> Ts_Node {
    c := cursor;
    if !cursor_usable(*c, "current_node") return .{};
    return .{ C.ts_tree_cursor_current_node(*c.raw), c.tree, c.serial };
} @UseResult

// The field name of the node the cursor is at, static, or "".
current_field_name :: (cursor: Ts_Tree_Cursor) -> string {
    c := cursor;
    if !cursor_usable(*c, "current_field_name") return "";
    return to_string(C.ts_tree_cursor_current_field_name(*c.raw));
} @UseResult

// How far below its starting node the cursor is.
current_depth :: (cursor: Ts_Tree_Cursor) -> int {
    c := cursor;
    if !cursor_usable(*c, "current_depth") return 0;
    return C.ts_tree_cursor_current_depth(*c.raw);
} @UseResult

// ---- Queries ----------------------------------------------------------------------------------------------------

// A compiled query: S-expression patterns with `@captures`, matched against trees. Make one with [compile_query], run
// it with [matches] or [captures], and [close] it. See tree-sitter's documentation for the query language.
//
// These predicates are evaluated, filtering matches as tree-sitter's own tools do: `#eq?`, `#not-eq?`, `#any-eq?`,
// `#any-not-eq?`, comparing a capture's text with a string or another capture; `#match?`, `#not-match?`,
// `#any-match?`, `#any-not-match?`, with a regular expression in RE2's syntax, searched for anywhere in the text (see
// "Regular expressions" in README.md, and libs/uniform); and `#any-of?`, `#not-any-of?`. Directives ending in `!`, such as `#set!`, are accepted
// and change nothing. Any other predicate, `#is?` and `#is-not?` among them, makes [compile_query] fail with
// `.QUERY_PREDICATE` rather than be silently ignored. [Ts_Query_Options] limits how large the regular expressions may be.
Ts_Query :: struct {
    handle: *C.TSQuery;
    language: Ts_Language;
    capture_names: [] string; // By capture index, without the `@`. The names are the query's, and last as long as it
    pattern_count: int;
    error: Ts_Error; // Set by a [matches] or [captures] loop that couldn't run, and cleared when one starts
    predicates: [][] Query_Predicate; // By pattern
    allocator: Allocator;
}

// What [compile_query] lets a query's regular expressions take. They bound what a query from someone else can do: the memory it keeps, 8 bytes
// for an instruction, and the time of a search, which grows with the instructions times the length of the node's text. A letter takes an
// instruction, `\pL` about 1,500, and `x{100}` a hundred times what `x` does. Of 352 expressions in highlighting queries, the largest takes 5,553 and
// 880,000 steps to compile, and those of one file together 11,861 and 1.9 million at most.
Ts_Query_Options :: struct {
    max_regex_instructions := 10_000; // For each expression. libs/uniform takes at most 100,000.
    max_total_regex_instructions := 100_000; // For all in the query together.
    max_total_compile_steps := 50_000_000; // For compiling all of them, in steps of at most about 5 ns: 0.25 s.
}

// Compiles `source`, one or more patterns, for `language`. On failure the error's kind says what's wrong and `offset`
// where, in bytes from the start of `source`. Pair it with [close], which is safe even when this fails.
//
// ```jai
// query, error := compile_query(language(.JSON), "(pair key: (string) @key value: (number) @value)");
// defer close(*query);
// assert(error.kind == .NONE && query.capture_names.count == 2 && query.capture_names[1] == "value");
// _, error = compile_query(language(.JSON), "(pair key: (strin))");
// assert(error.kind == .QUERY_NODE_TYPE && error.offset == 12);
// ```
compile_query :: (language: Ts_Language, source: string, options := Ts_Query_Options.{}) -> Ts_Query, Ts_Error {
    if !language.handle return .{}, not_open("compile_query", "a zero language");
    if source.count > 0xFFFF_FFFF return .{}, .{ .INVALID_ARGUMENT, 0, "tree-sitter.compile_query: the query is over 4 GiB" };
    offset: u32;
    kind: C.TSQueryError;
    handle := C.ts_query_new(language.handle, source.data, cast(u32) source.count, *offset, *kind);
    if !handle return .{}, query_error(source, offset, kind);

    q: Ts_Query;
    q.handle = handle;
    q.language = language;
    q.allocator = context.allocator;
    q.pattern_count = C.ts_query_pattern_count(handle);
    q.capture_names = NewArray(C.ts_query_capture_count(handle), string);
    for *q.capture_names {
        length: u32;
        name := C.ts_query_capture_name_for_id(handle, cast(u32) it_index, *length);
        it.* = .{ length, name };
    }
    error := read_predicates(*q, source, options);
    if error.kind {
        close(*q);
        return .{}, error;
    }
    return q, .{};
} @Opens

// Frees the query and zeroes it. Safe twice, and on a zero or failed value.
close :: (query: *Ts_Query) {
    if query.handle {
        C.ts_query_delete(query.handle);
        push_allocator(query.allocator);
        for pattern: query.predicates {
            for *pattern {
                Uniform.close(*it.regex); // does nothing for the other kinds
                array_free(it.values);
            }
            array_free(pattern);
        }
        array_free(query.predicates);
        array_free(query.capture_names);
    }
    query.* = .{};
}

// One captured node: the node, the capture's name without the `@` (the query's, lasting as long as it), its index in
// `capture_names`, and the index of the pattern that matched.
Ts_Capture :: struct {
    node: Ts_Node;
    name: string;
    index: int;
    pattern: int;
}

// One match of a pattern: which pattern, from 0 in the order they're written, and what it captured. `captures` lasts
// until the loop moves on.
Ts_Match :: struct {
    pattern: int;
    captures: [] Ts_Capture;
}

// The first node `match` captured as `name`, or a null node if it captured none: see [is_null].
capture :: (match: Ts_Match, name: string) -> Ts_Node {
    for match.captures if it.name == name return it.node;
    return .{};
} @UseResult

// Every match of the query under `node`, for `for`: `for match: matches(*query, node)`. `it` is a [Ts_Match], in the
// order the matches finish, and its captures last until the loop moves on. Matches failing a predicate are left out.
// A zero or closed query, or a null node, gives no matches and sets `query.error`.
//
// ```jai
// tree := parse(language(.JSON), "{\"a\": 1, \"b\": \"x\", \"c\": 3}");
// defer close(*tree);
// query := compile_query(language(.JSON), "(pair key: (string (string_content) @key) value: (number))");
// defer close(*query);
// keys: [..] string;
// defer array_free(keys);
// for matches(*query, root_node(*tree)) array_add(*keys, text(it.captures[0].node));
// assert(keys.count == 2 && keys[0] == "a" && keys[1] == "c");
// ```
matches :: (query: *Ts_Query, node: Ts_Node) -> Ts_Query_Matches {
    return .{ query, node };
} @UseResult

// What [matches] returns, for `for`.
Ts_Query_Matches :: struct {
    query: *Ts_Query;
    node: Ts_Node;
}

// Every capture of the query under `node`, in the order they appear in the source, for `for`:
// `for capture: captures(*query, node)`. `it` is a [Ts_Capture]. Captures of matches failing a predicate are left out.
// A zero or closed query, or a null node, gives none and sets `query.error`.
//
// ```jai
// tree := parse(language(.C), "int main(void) { return add(1, 2); }");
// defer close(*tree);
// query := compile_query(language(.C), "(function_definition declarator: (function_declarator declarator: (identifier) @defined)) (call_expression function: (identifier) @called)");
// defer close(*query);
// seen: [..] string;
// defer array_free(seen);
// for captures(*query, root_node(*tree)) array_add(*seen, tprint("%=%", it.name, text(it.node)));
// assert(seen.count == 2 && seen[0] == "defined=main" && seen[1] == "called=add");
// ```
captures :: (query: *Ts_Query, node: Ts_Node) -> Ts_Query_Captures {
    return .{ query, node };
} @UseResult

// What [captures] returns, for `for`.
Ts_Query_Captures :: struct {
    query: *Ts_Query;
    node: Ts_Node;
}

for_expansion :: (run: Ts_Query_Matches, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "tree-sitter.matches: this goes forward, by value";
    it_index := -1;
    it: Ts_Match;
    query := run.query;
    cursor := start_query(query, run.node, "matches");
    defer if cursor C.ts_query_cursor_delete(cursor);
    found: [..] Ts_Capture;
    defer array_free(found);
    while cursor {
        m: C.TSQueryMatch;
        if !C.ts_query_cursor_next_match(cursor, *m) break;
        if !predicates_hold(query, m, run.node.tree) continue;
        it_index += 1;
        found.count = 0;
        for i: 0..cast(int) m.capture_count - 1 array_add(*found, to_capture(query, m, m.captures[i], run.node.tree));
        it = .{ m.pattern_index, found };
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

for_expansion :: (run: Ts_Query_Captures, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "tree-sitter.captures: this goes forward, by value";
    it_index := -1;
    it: Ts_Capture;
    query := run.query;
    cursor := start_query(query, run.node, "captures");
    defer if cursor C.ts_query_cursor_delete(cursor);
    while cursor {
        m: C.TSQueryMatch;
        capture_index: u32;
        if !C.ts_query_cursor_next_capture(cursor, *m, *capture_index) break;
        if !predicates_hold(query, m, run.node.tree) {
            C.ts_query_cursor_remove_match(cursor, m.id);
            continue;
        }
        it_index += 1;
        it = to_capture(query, m, m.captures[capture_index], run.node.tree);
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// ---- Private ----------------------------------------------------------------------------------------------------

#scope_module

Predicate_Kind :: enum u8 {
    EQ;
    MATCH;
    ANY_OF;
}

// One predicate of a pattern, read once by [compile_query].
Query_Predicate :: struct {
    kind: Predicate_Kind;
    negated: bool;
    any: bool; // `#any-...`: one node of a quantified capture is enough, rather than all
    capture: u32;
    other_capture := -1; // For #eq? against another capture
    literal: string; // For #eq? against a string, and the pattern of #match?
    values: [] string; // For #any-of?
    regex: Uniform.Uniform_Regex; // For #match?
}

not_open :: (procedure: string, what: string) -> Ts_Error {
    return .{ .NOT_OPEN, 0, tprint("tree-sitter.%: %", procedure, what) };
}

// False for a null node. For a node whose tree was closed, replaced or moved, fails an assertion that says so, then
// false, so that builds without assertions get empty answers rather than reading freed memory.
usable :: (node: Ts_Node, procedure: string) -> bool {
    if !node.raw.id return false;
    if !node.tree || node.tree.handle != node.raw.tree || node.tree.serial != node.serial {
        assert(false, "tree-sitter.%: this node's Ts_Tree was closed, replaced or moved. A node lasts as long as the Ts_Tree it came from stays where it was.", procedure);
        return false;
    }
    return true;
}

cursor_usable :: (cursor: *Ts_Tree_Cursor, procedure: string) -> bool {
    if !cursor.tree return false;
    if cursor.tree.handle != cast(*C.TSTree) cursor.raw.tree || cursor.tree.serial != cursor.serial {
        assert(false, "tree-sitter.%: this cursor's Ts_Tree was closed, replaced or moved. A cursor lasts as long as the Ts_Tree it came from stays where it was.", procedure);
        return false;
    }
    return true;
}

wrap :: (from: Ts_Node, raw: C.TSNode) -> Ts_Node {
    if !raw.id return .{};
    return .{ raw, from.tree, from.serial };
}

from_c :: (p: C.TSPoint) -> Ts_Point {
    return .{ p.row, p.column };
}

to_c :: (p: Ts_Point) -> C.TSPoint {
    return .{ cast(u32) clamp(p.row, 0, 0xFFFF_FFFF), cast(u32) clamp(p.column, 0, 0xFFFF_FFFF) };
}

from_c :: (r: C.TSRange) -> Ts_Range {
    return .{ r.start_byte, r.end_byte, from_c(r.start_point), from_c(r.end_point) };
}

to_c :: (e: Ts_Input_Edit) -> C.TSInputEdit {
    to_u32 :: (x: int) -> u32 {
        return cast(u32) clamp(x, 0, 0xFFFF_FFFF);
    }
    return .{ to_u32(e.start_byte), to_u32(e.old_end_byte), to_u32(e.new_end_byte), to_c(e.start_point), to_c(e.old_end_point), to_c(e.new_end_point) };
}

query_error :: (source: string, offset: u32, kind: C.TSQueryError) -> Ts_Error {
    at := cast(int) offset;
    p := point_at(source, at);
    // What tree-sitter names, at the offset: the identifier there.
    end := at;
    while end < source.count && (is_alnum(source[end]) || source[end] == #char "_" || source[end] == #char "-" || source[end] == #char "." || source[end] == #char "?" || source[end] == #char "!") end += 1;
    word := slice(source, at, end - at);
    where := tprint("at line %, column % (offset %)", p.row + 1, p.column + 1, at);
    if kind == {
        case .TSQueryErrorNodeType; return .{ .QUERY_NODE_TYPE, at, tprint("tree-sitter.compile_query: unknown node type `%` %", word, where) };
        case .TSQueryErrorField; return .{ .QUERY_FIELD, at, tprint("tree-sitter.compile_query: unknown field `%` %", word, where) };
        case .TSQueryErrorCapture; return .{ .QUERY_CAPTURE, at, tprint("tree-sitter.compile_query: unknown capture `@%` %", word, where) };
        case .TSQueryErrorStructure; return .{ .QUERY_STRUCTURE, at, tprint("tree-sitter.compile_query: a pattern that can never match %", where) };
        case .TSQueryErrorLanguage; return .{ .QUERY_LANGUAGE, at, "tree-sitter.compile_query: the language can't be used for queries" };
    }
    return .{ .QUERY_SYNTAX, at, tprint("tree-sitter.compile_query: invalid syntax %", where) };
}

// Reads every pattern's predicates, checking each, and compiling regular expressions once.
read_predicates :: (q: *Ts_Query, source: string, options: Ts_Query_Options) -> Ts_Error {
    q.predicates = NewArray(q.pattern_count, [] Query_Predicate);
    regex_instructions := 0; // Of all so far
    compile_steps := 0;
    for pattern: 0..q.pattern_count - 1 {
        number := -1; // Of the predicate in its pattern, directives included
        step_count: u32;
        steps_raw := C.ts_query_predicates_for_pattern(q.handle, cast(u32) pattern, *step_count);
        steps: [] C.TSQueryPredicateStep = .{ step_count, steps_raw };
        list: [..] Query_Predicate;
        start := 0;
        while start < steps.count {
            end := start;
            while end < steps.count && steps[end].type != .TSQueryPredicateStepTypeDone end += 1;
            args := array_view(steps, start, end - start);
            start = end + 1;
            if !args.count continue;
            number += 1;
            place := Predicate_Place.{ source, q.handle, pattern, number };
            if args[0].type != .TSQueryPredicateStepTypeString return predicate_error(place, "", "a predicate must start with its name");
            name := string_value(q, args[0].value_id);
            args = array_view(args, 1, args.count - 1);
            if ends_with(name, "!") continue; // A directive: it attaches data, and filters nothing

            p: Query_Predicate;
            base := name;
            if base == "not-any-of?" {
                p.negated = true;
                base = "any-of?";
            }
            if base != "any-of?" {
                if begins_with(base, "any-") {
                    p.any = true;
                    base = slice(base, 4, base.count - 4);
                }
                if begins_with(base, "not-") {
                    p.negated = true;
                    base = slice(base, 4, base.count - 4);
                }
            }
            if base == {
                case "eq?";
                    p.kind = .EQ;
                    if args.count != 2 || args[0].type != .TSQueryPredicateStepTypeCapture {
                        q.predicates[pattern] = list;
                        return predicate_error(place, name, "takes a capture, then a capture or a string");
                    }
                    p.capture = args[0].value_id;
                    if args[1].type == .TSQueryPredicateStepTypeCapture p.other_capture = args[1].value_id;
                    else p.literal = string_value(q, args[1].value_id);
                case "match?";
                    p.kind = .MATCH;
                    if args.count != 2 || args[0].type != .TSQueryPredicateStepTypeCapture || args[1].type != .TSQueryPredicateStepTypeString {
                        q.predicates[pattern] = list;
                        return predicate_error(place, name, "takes a capture, then a regular expression as a string");
                    }
                    p.capture = args[0].value_id;
                    p.literal = string_value(q, args[1].value_id);
                    regex, regex_error := Uniform.compile_regex(p.literal, .{ max_instructions = options.max_regex_instructions, max_compile_steps = options.max_total_compile_steps - compile_steps });
                    regex_instructions += regex.instructions;
                    compile_steps += regex.compile_steps;
                    problem: string;
                    if regex_error.kind == .TOO_LARGE {
                        problem = tprint("has a regular expression that's too large: % (Ts_Query_Options.max_regex_instructions is %, and those before it took % of max_total_compile_steps, %)", regex_error.message, options.max_regex_instructions, compile_steps, options.max_total_compile_steps);
                    } else if regex_error.kind != .NONE {
                        problem = tprint("has a bad regular expression \"%\": % (at % in it)", p.literal, regex_error.message, regex_error.position);
                    } else if regex_instructions > options.max_total_regex_instructions {
                        problem = tprint("and those before it have regular expressions that are too large together (Ts_Query_Options.max_total_regex_instructions is %)", options.max_total_regex_instructions);
                    }
                    if problem {
                        Uniform.close(*regex);
                        q.predicates[pattern] = list;
                        return predicate_error(place, name, problem);
                    }
                    p.regex = regex;
                case "any-of?";
                    p.kind = .ANY_OF;
                    if args.count < 1 || args[0].type != .TSQueryPredicateStepTypeCapture {
                        q.predicates[pattern] = list;
                        return predicate_error(place, name, "takes a capture, then strings");
                    }
                    p.capture = args[0].value_id;
                    p.values = NewArray(args.count - 1, string);
                    for i: 1..args.count - 1 {
                        if args[i].type != .TSQueryPredicateStepTypeString {
                            array_free(p.values);
                            q.predicates[pattern] = list;
                            return predicate_error(place, name, "takes a capture, then strings");
                        }
                        p.values[i - 1] = string_value(q, args[i].value_id);
                    }
                case;
                    q.predicates[pattern] = list;
                    return predicate_error(place, name, "isn't one this module evaluates: #eq?, #match?, #any-of? and their not- and any- forms are, and directives ending in ! are ignored");
            }
            array_add(*list, p);
        }
        q.predicates[pattern] = list;
    }
    return .{};
}

// Which predicate an error is about: the `number`th of a pattern, in the order they're written.
Predicate_Place :: struct {
    source: string;
    handle: *C.TSQuery;
    pattern: int;
    number: int;
}

// `name` is the predicate's name without its `#`. The offset is where the `#` is.
predicate_error :: (place: Predicate_Place, name: string, problem: string) -> Ts_Error {
    start := C.ts_query_start_byte_for_pattern(place.handle, cast(u32) place.pattern);
    end := C.ts_query_end_byte_for_pattern(place.handle, cast(u32) place.pattern);
    at := find_predicate(place.source, start, end, place.number);
    if at < 0 at = start;
    p := point_at(place.source, at);
    return .{ .QUERY_PREDICATE, at, tprint("tree-sitter.compile_query: #% % at line %, column % (offset %)", name, problem, p.row + 1, p.column + 1, at) };
}

// Where the `number`th `(#name` or `(.name` between `start` and `end` has its `#` or `.`, or -1. Those in comments and strings don't count.
find_predicate :: (source: string, start: int, end: int, number: int) -> int {
    // Past spaces and comments.
    skip :: (source: string, i: int, end: int) -> int {
        at := i;
        while at < end {
            if source[at] == #char ";" {
                while at < end && source[at] != #char "\n" at += 1;
            } else if source[at] != #char " " && source[at] != #char "\t" && source[at] != #char "\r" && source[at] != #char "\n" break;
            else at += 1;
        }
        return at;
    }
    seen := 0;
    i := skip(source, start, end);
    while i < end {
        c := source[i];
        i += 1;
        if c == #char "\"" {
            while i < end && source[i] != #char "\"" {
                if source[i] == #char "\\" i += 1;
                i += 1;
            }
            i += 1;
        } else if c == #char "(" {
            i = skip(source, i, end);
            if i + 1 < end && (source[i] == #char "#" || source[i] == #char ".") && is_alpha(source[i + 1]) {
                if seen == number return i;
                seen += 1;
            }
        }
        i = skip(source, i, end);
    }
    return -1;
}

string_value :: (q: *Ts_Query, id: u32) -> string {
    length: u32;
    data := C.ts_query_string_value_for_id(q.handle, id, *length);
    return .{ length, data };
}

// A query cursor running `q` under `node`, or null, with `q.error` saying why. Clears `q.error` first.
start_query :: (q: *Ts_Query, node: Ts_Node, procedure: string) -> *C.TSQueryCursor {
    q.error = .{};
    if !q.handle {
        q.error = not_open(procedure, "a zero or closed query");
        return null;
    }
    if !usable(node, procedure) {
        q.error = .{ .INVALID_ARGUMENT, 0, tprint("tree-sitter.%: a null node", procedure) };
        return null;
    }
    cursor := C.ts_query_cursor_new();
    C.ts_query_cursor_exec(cursor, q.handle, node.raw);
    return cursor;
}

to_capture :: (q: *Ts_Query, m: C.TSQueryMatch, c: C.TSQueryCapture, tree: *Ts_Tree) -> Ts_Capture {
    return .{ .{ c.node, tree, tree.serial }, q.capture_names[c.index], c.index, m.pattern_index };
}

predicates_hold :: (q: *Ts_Query, m: C.TSQueryMatch, tree: *Ts_Tree) -> bool {
    if m.pattern_index >= q.predicates.count return true;
    captures: [] C.TSQueryCapture = .{ m.capture_count, m.captures };
    for *p: q.predicates[m.pattern_index] {
        // Every node captured under p.capture; "all" unless `any`. A capture with no nodes passes, as in tree-sitter.
        passed_any := false;
        failed_any := false;
        for c: captures {
            if c.index != p.capture continue;
            node_text := text(.{ c.node, tree, tree.serial });
            ok: bool;
            if p.kind == {
                case .EQ;
                    if p.other_capture >= 0 {
                        ok = false;
                        for other: captures if other.index == cast(u32) p.other_capture {
                            ok = node_text == text(.{ other.node, tree, tree.serial });
                            break;
                        }
                    } else {
                        ok = node_text == p.literal;
                    }
                case .MATCH;
                    ok = Uniform.matches(*p.regex, node_text);
                case .ANY_OF;
                    ok = array_find(p.values, node_text);
            }
            if p.negated ok = !ok;
            if ok passed_any = true;
            else failed_any = true;
        }
        if p.any {
            if failed_any && !passed_any return false;
        } else {
            if failed_any return false;
        }
    }
    return true;
}
