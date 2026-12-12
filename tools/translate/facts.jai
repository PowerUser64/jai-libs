// What the compiler knows about the code and the text doesn't say. Only a metaprogram can ask: `gather_facts` is for `#run`.
//
// What the compiler gives a metaprogram in Jacket 0.45.0, which decides how this is used:
// - A typechecked message has every declaration, procedure header, procedure body and struct of the files compiled, with the nodes inside.
//   Each node has its file and its place, from line and column 1, with columns in bytes: exact enough to edit the text at.
// - Bodies come whether anything calls them or not, and so do those of macros, of procedures inside procedures and structs, and of
//   polymorphic procedures nobody instantiates. Their calls are resolved as far as they can be.
// - There's nothing for a branch of #if that isn't taken, or for #assert, #run, #load, #import and library directives outside a procedure.
// - A call's `resolved_procedure_expression` is the first overload, whichever is called. So how many values a call returns is taken from the type of
//   what it calls, which is right, and `New` is the standard library's only if the program has no procedure of that name at all.
// - In the body of a polymorphic procedure or struct itself the types are guesses too, and its instances in one program needn't be all there can be.
//   What calls return there isn't believed.
// - A program that fails to compile gives what was checked before the error, if anything.
// So one workspace is compiled per target, to reach the branches for each system, and the rules fall back on the text elsewhere.

Facts :: struct {
    files: [..] *File_Facts;
    own: Table(string, bool);   // the names of the procedures in all these files
    constants: Table(string, bool);   // the constants in all these files and the structs in them, by name: whether one of that name is an s64
    integers: Table(string, bool);    // the names of all integer constants there, with a type of their own or not
    float32_constants: Table(string, bool);   // the names of float32 constants that a float32 can't hold as they're written
    constant_values: Table(string, Constant_Value);   // by name
    settled: Table(string, bool);     // the names of integer constants without a type that a variable or a parameter has its type from
    macros: Table(string, bool);      // the names of all macros seen, the standard library's too
    operator_macros: bool;   // is there one outside the standard library? It's used without a name
    failed: [..] string;   // "file for target", for each program that didn't compile
    last_load: *void;      // for file_of
    last_file: *File_Facts;
}

// Files compiled together, each as if the first loaded it: one for a program or module, all of a folder's for its tests.
Program :: struct {
    files: [..] string;
    imported: bool;            // compile a module by importing it: one with #module_parameters can't be a program
    only_for: [..] string;     // if not empty, skip this one when every file here is known from an earlier program: just the systems are wanted
}

File_Facts :: struct {
    path: string;
    systems: int;                   // OS_WINDOWS, OS_LINUX and OS_MACOS, for the targets that loaded it, whether or not they then compiled
    known: int;                     // the systems for which a program with this file compiled: nothing is missing here for those, even if they don't load it
    returns: Table(s64, int);       // by the place of `return`: how many values the single expression returned gives. 0: not said. -1: it differs
    calls: Table(s64, string);      // by the place a call starts: the name of the procedure, if its first overload is the standard library's, or "" if it's the program's
    macro_calls: Table(s64, bool);  // by the place a call starts: those of a macro, whatever its name there
    compared: Table(s64, Compared); // by the place where `a != b` starts: the type of a
    ifxes: Table(s64, string);      // by the place of an `ifx` between integer constants that have no type of their own: the type Jacket gives it. "differs" in a polymorphic body, "other" for
                                    // what isn't a number, and "" for an `ifx` between anything else
    ifx_members: Table(s64, [] string);   // by the same place: the X of each `E.X` or `Module.X` in it, for which the compiler says only that it's a constant
    libraries: Table(s64, int);     // by the place of the name: the systems for which a declaration such as `m :: #system_library "m";` was compiled
    numbers: Table(s64, Number);    // by the place where an integer starts that Jacket turns into a float by itself, and the official compiler doesn't
    polymorphic: [..] Places;       // the bodies of polymorphic procedures and structs: what is known about a place in them is from some instances
    long_numbers: Table(s64, bool);     // by place: each number with a decimal point in float32 arithmetic whose result isn't cast
    array_literals: Table(s64, bool);   // by place: each `.{}` for an array that isn't a view
    type_casts: Table(s64, bool);   // by the place of a cast to Type: whether it's from a pointer
    constant_pointers: Table(s64, Pointed);   // by the place of the name of a constant that is null with a cast: what to
    values: Value_Facts;            // see values.jai
}

Compared :: enum u8 { UNKNOWN; FLOAT; NO_FLOAT; }

Places :: struct { from, to: s64; }

Number :: struct {
    type: string;   // what it's turned into, or "differs"
    form: enum u8 {
        SIMPLE;     // a cast can stand right before it
        AUTO;       // `xx`, for which a cast can stand
        COMPOUND;   // a sum or an ifx: the cast would need parentheses
    };
    systems: int;   // those for which that was seen
    member: string; // the X of `Module.X`, for which the compiler says only that it's a constant
    exact: [] string;   // a cast in an expression of constants is only right if a float32 holds all of these constants
}

Target :: struct {
    os: Operating_System_Tag;
    cpu: CPU_Tag;
}

// Compiles each program, or module (its module.jai), for each target, without output, and collects what the rules ask.
// `import_path` is added to this workspace's own. One that fails to compile is in `facts.failed`, and fails this whole compile at
// its end, as a failed workspace always does, though whatever this metaprogram does with the facts still happens.
// What a program's #run writes without a whole path, or where its output goes, lands in PROGRAMS_FOLDER.
// With `memory`, in bytes: once this process has taken more, the programs that are left are in `facts.failed` too. Only known on Linux.
gather_facts :: (facts: *Facts, programs: [] Program, targets: [] Target, import_path: [] string, memory := 0) {
    make_directory_if_it_does_not_exist(PROGRAMS_FOLDER, recursive = true);
    working_folder := get_working_directory();
    set_working_directory(PROGRAMS_FOLDER);
    defer set_working_directory(working_folder);
    for program: programs {
        needed := program.only_for.count == 0;
        for program.only_for { f := find_file(facts, it); if !f || !f.systems needed = true; }
        if !needed continue;
        if memory && memory_taken() > memory {
            array_add(*facts.failed, sprint("% (it wasn't compiled, since this run has taken % GB of memory already: name fewer files at a time)", program.files[0], memory_taken() >> 30));
            continue;
        }
        one: Gathering;
        one.facts, one.program, one.import_path = facts, program, import_path;
        compiled := compile_for_each(targets, *one, (target: Target, one: *Gathering) -> bool {
            return gather_from(one.facts, one.program, target, one.import_path, *one.loaded);
        });
        for one.loaded it.known |= compiled;
    }
}

Gathering :: struct {
    facts: *Facts;
    program: Program;
    import_path: [] string;
    loaded: [..] *File_Facts;
}

// Returns the systems for which `compile` succeeded. This system comes first, and a program that fails here is left at that: it wouldn't tell enough about the others, and
// Jacket 0.45.0 can end the whole process when it compiles such a one for another system (two libraries that read files in a `#run` behind an `#if`).
compile_for_each :: (targets: [] Target, data: *$T, compile: (target: Target, data: *T) -> bool) -> systems: int {
    compiled := 0;
    host_failed := false;
    for targets if it.os == OS {
        if compile(it, data) compiled |= system_of(it.os);
        else host_failed = true;
    }
    if !host_failed for targets if it.os != OS && compile(it, data) compiled |= system_of(it.os);
    return compiled;
}

// 0 where it isn't known.
memory_taken :: () -> int {
    #if OS == .LINUX {
        // "VmRSS:	  123456 kB" is a line of it. The file has no size, so read_entire_file would read nothing.
        text: [4096] u8;
        file := Posix.open("/proc/self/status", Posix.O_RDONLY);
        if file < 0 return 0;
        defer Posix.close(file);
        count := Posix.read(file, text.data, text.count);
        found, _, rest := split_from_left(string.{max(count, 0), text.data}, "VmRSS:");
        if found return string_to_int(trim_left(rest)) * 1024;
    }
    return 0;
}

PROGRAMS_FOLDER :: #run normalized_path(tprint("%.build/programs", #filepath));

// The standard targets: the systems this repository supports, with macOS standing for arm64 too.
DEFAULT_TARGETS :: Target.[.{.LINUX, .X64}, .{.WINDOWS, .X64}, .{.MACOS, .ARM64}];

// "/a/b/../c/./d.jai" -> "/a/c/d.jai"
normalized_path :: (path: string) -> string {
    parts: [..] string;
    for split(replace(path, "\\", "/",, temp), "/",, temp) {
        if it == "." continue;
        if it == ".." && parts.count > 1 { pop(*parts); continue; }
        array_add(*parts, it);
    }
    return join(..parts, "/");
}

#scope_file

// Says whether it compiled.
gather_from :: (facts: *Facts, program: Program, target: Target, import_path: [] string, loaded: *[..] *File_Facts) -> bool {
    w := Compiler.compiler_create_workspace("translate");
    #if OS != .WINDOWS table_reset(*copied_types);
    options := Compiler.get_build_options();
    options.output_type = .NO_OUTPUT;
    options.output_path = PROGRAMS_FOLDER;
    options.text_output_flags = 0;
    options.compile_time_command_line = .[];   // these words are for this metaprogram, not for one it compiles
    options.os_target = target.os;
    options.cpu_target = target.cpu;
    // MODULES_ONLY checks everything in the program's own files and, of the modules it imports, what it uses: a generated c/module.jai
    // can hold constants that don't compile, as long as nobody uses them. A module that has to be imported needs NONE to be checked at all.
    options.dead_code_elimination = ifx program.imported then .NONE else .MODULES_ONLY;
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, ..import_path);
    options.import_path = paths;
    Compiler.set_build_options(options, w);

    Compiler.compiler_begin_intercept(w);
    system := system_of(target.os);
    compiled := true;
    if program.imported Compiler.add_build_string(tprint("Imported :: #import,file \"%\";\nmain :: () { }\n", program.files[0]), w);
    else for program.files Compiler.add_build_file(it, w);
    while true {
        message := Compiler.compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Compiler.Message_Complete) message;
            compiled = complete.error_code == .NONE;
            if !compiled array_add(*facts.failed, sprint("% for % %", program.files[0], target.os, target.cpu));
            break;
        }
        if message.kind == .FILE {
            file := cast(*Compiler.Message_File) message;
            if !file.from_a_string && !is_standard(file.fully_pathed_filename) {
                f := find_file(facts, file.fully_pathed_filename);
                if !f f = add_file(facts, file.fully_pathed_filename);
                f.systems |= system;
                array_add_if_unique(loaded, f);
            }
        }
        if message.kind == .TYPECHECKED {
            checked := cast(*Compiler.Message_Typechecked) message;
            for checked.declarations {
                note_constant(facts, it.expression);
                note_library(facts, it.expression, system);
                note_numbers(facts, it.expression, system);
                note_values(facts, it.expression, system);
                for node: it.subexpressions { note_numbers(facts, node, system); note_values(facts, node, system); }
            }
            for checked.procedure_headers {
                note_header(facts, it.expression);
                for node: it.expression.arguments note_numbers(facts, node, system);   // default values
                for node: it.subexpressions note_numbers(facts, node, system);
                note_default_values(facts, it.expression, it.subexpressions, system);
            }
            for checked.structs for node: it.subexpressions if node.kind == .DECLARATION note_constant(facts, cast(*Compiler.Code_Declaration) node);
            for checked.procedure_bodies {
                polymorphic := (it.expression.header.procedure_flags & .POLYMORPHIC) != 0;
                if polymorphic note_polymorphic(facts, it.expression);
                names := names_in(it.expression, it.subexpressions);
                undeclared = *names;
                defer undeclared = null;
                for node: it.subexpressions { note_node(facts, node, polymorphic); note_numbers(facts, node, system); note_values(facts, node, system); }
            }
            // The bodies in a struct come by themselves, but not as polymorphic when it's the struct that is.
            for checked.structs for node: it.subexpressions { note_numbers(facts, node, system); note_values(facts, node, system); }   // defaults of members
            for checked.structs if it.expression.arguments_block {
                note_polymorphic(facts, it.expression);
                for node: it.subexpressions note_node(facts, node, true);
            }
        }
    }
    Compiler.compiler_end_intercept(w);
    Compiler.compiler_destroy_workspace(w);
    return compiled;
}

#scope_module

find_file :: (facts: *Facts, path: string) -> *File_Facts {
    if !path return null;
    wanted := normalized_path(path,, temp);
    for facts.files if it.path == wanted return it;
    return null;
}

returned_values :: (f: *File_Facts, token: Token) -> int {
    column := ifx begins_with(token.text, "`") then token.column + 1 else token.column;
    found, values := table_find(*f.returns, place(token.line, column));
    return ifx found && values > 0 then values else 0;
}

// Whose the procedure called is, as far as the compiler says. PROGRAM doesn't rule out that the standard library has an overload, and that's the one called.
Whose :: enum u8 { UNKNOWN; STANDARD; PROGRAM; }

called_procedure :: (facts: *Facts, f: *File_Facts, token: Token) -> Whose {
    found, name := table_find(*f.calls, place(token.line, token.column));
    if !found return .UNKNOWN;
    if !name return .PROGRAM;
    return ifx table_find_pointer(*facts.own, name) then Whose.UNKNOWN else .STANDARD;
}

// Did the compiler check the code that this `return` is in, for some target?
was_checked :: (f: *File_Facts, token: Token) -> bool {
    return table_find_pointer(*f.returns, place(token.line, ifx begins_with(token.text, "`") then token.column + 1 else token.column)) != null;
}

ifx_type :: (facts: *Facts, f: *File_Facts, token: Token) -> known: bool, type: string {
    key := place(token.line, token.column);
    found, type := table_find(*f.ifxes, key);
    _, members := table_find(*f.ifx_members, key);
    for members {
        // A constant with a type of its own, as `kResultTrue: s32 : 0`, gives it to the whole `ifx`.
        seen, is_s64 := table_find(*facts.constants, it);
        if seen && !is_s64 return true, "";
    }
    return found, type;
}

library_systems :: (f: *File_Facts, token: Token) -> int {
    _, systems := table_find(*f.libraries, place(token.line, token.column));
    return systems;
}

// `systems`: those that the code is for. Where one of them has a float there, or wasn't seen, the type is "differs".
integer_to_float :: (facts: *Facts, f: *File_Facts, token: Token, systems: int) -> Number, found: bool {
    key := place(token.line, token.column);
    found, number := table_find(*f.numbers, key);
    if !found return number, false;
    if systems & ~number.systems number.type = "differs";
    for f.polymorphic if key >= it.from && key <= it.to number.type = "differs";
    if found && number.member && !table_find_pointer(*facts.integers, number.member) return number, false;   // not an integer
    return number, found;
}

is_in_float32_arithmetic :: (f: *File_Facts, token: Token) -> bool { return table_find_pointer(*f.long_numbers, place(token.line, token.column)) != null; }

is_array_literal :: (f: *File_Facts, token: Token) -> bool { return table_find_pointer(*f.array_literals, place(token.line, token.column)) != null; }

calls_macro :: (f: *File_Facts, token: Token) -> bool { return table_find_pointer(*f.macro_calls, place(token.line, token.column)) != null; }

compared_type :: (f: *File_Facts, token: Token) -> Compared {
    key := place(token.line, token.column);
    for f.polymorphic if key >= it.from && key <= it.to return .UNKNOWN;
    _, type := table_find(*f.compared, key);
    return type;
}

cast_to_type :: (f: *File_Facts, token: Token) -> known: bool, from_pointer: bool {
    found, from_pointer := table_find(*f.type_casts, place(token.line, token.column));
    return found, from_pointer;
}

#scope_module

Compiler :: #import "Compiler";

system_of :: (os: Operating_System_Tag) -> int {
    if os == {
        case .WINDOWS; return OS_WINDOWS;
        case .LINUX;   return OS_LINUX;
        case .MACOS;   return OS_MACOS;
    }
    return OS_OTHER;
}

place :: (line: int, column: int) -> s64 { return line << 32 | column; }

// The file that the node is in. Most nodes are in the same one as the node before, and comparing paths for each of them takes long.
file_of :: (facts: *Facts, node: *Compiler.Code_Node) -> *File_Facts {
    if !node.enclosing_load return null;
    if facts.last_load != node.enclosing_load {
        facts.last_load = node.enclosing_load;
        facts.last_file = find_file(facts, node.enclosing_load.fully_pathed_filename);   // null for the standard library's
    }
    return facts.last_file;
}

add_file :: (facts: *Facts, path: string) -> *File_Facts {
    f := New(File_Facts);
    f.path = normalized_path(path);
    array_add(*facts.files, f);
    facts.last_load = null;
    return f;
}

is_standard :: (path: string) -> bool {
    return begins_with(normalized_path(path,, temp), normalized_path(Compiler.compiler_get_base_path(),, temp));
}

// Two constants of one name with different values, or one that isn't a number by itself, aren't known.
Constant_Value :: struct { known: bool; value: s64; }

note_constant_value :: (facts: *Facts, declaration: *Compiler.Code_Declaration) {
    if !declaration.name return;
    this: Constant_Value;
    if declaration.expression && declaration.expression.kind == .LITERAL && is_constant_integer(declaration.expression) {
        literal := cast(*Compiler.Code_Literal) declaration.expression;
        this.value = literal._s64;
        this.known = this.value >= 0 || (literal.value_flags & .MINUS_SIGN) != 0;
    }
    found, before := table_find(*facts.constant_values, declaration.name);
    if found && (before.known != this.known || before.value != this.value) this = .{};
    table_set(*facts.constant_values, ifx found then declaration.name else copy_string(declaration.name), this);
}

constant_value :: (facts: *Facts, name: string) -> known: bool, value: s64 {
    _, constant := table_find(*facts.constant_values, name);
    return constant.known, constant.value;
}

note_constant :: (facts: *Facts, declaration: *Compiler.Code_Declaration) {
    if !(declaration.flags & .IS_CONSTANT) || !declaration.name return;
    note_constant_value(facts, declaration);
    type := declaration.type;
    if declaration.type_inst && declaration.type_inst.result type = declaration.type_inst.result;
    if is_rounded_constant(declaration) && !table_find_pointer(*facts.float32_constants, declaration.name) table_add(*facts.float32_constants, copy_string(declaration.name), true);
    if declaration.expression && declaration.expression.kind == .CAST && declaration.enclosing_load {
        f := file_of(facts, declaration);
        under := type;
        while under && look(under).type == .VARIANT under = (cast(*Type_Info_Variant) look(under)).variant_of;
        pointed := Pointed.OTHER;
        if !under pointed = .UNKNOWN;
        else if look(under).type == .PROCEDURE pointed = .PROCEDURE;
        else if look(under).type == .POINTER pointed = .POINTER;
        if f table_set(*f.constant_pointers, place(declaration.l0, declaration.c0), pointed);
    }
    if (is_integer_type(type) || !type && is_constant_integer(declaration.expression)) && !table_find_pointer(*facts.integers, declaration.name) table_add(*facts.integers, copy_string(declaration.name), true);
    if !type || look(type).type != .INTEGER return;
    is_s64 := number_type(type) == "s64";
    found, before := table_find(*facts.constants, declaration.name);
    if found && (before || !is_s64) return;
    table_set(*facts.constants, copy_string(declaration.name), is_s64);
}

// The X of each `E.X` in an expression of constants.
collect_members :: (node: *Compiler.Code_Node, names: *[..] string) {
    if !node return;
    if node.kind == {
        case .UNARY_OPERATOR; collect_members((cast(*Compiler.Code_Unary_Operator) node).subexpression, names);
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if cast(s32) binary.operator_type != #char "." {
                collect_members(binary.left, names);
                collect_members(binary.right, names);
            } else if binary.right && binary.right.kind == .IDENT array_add(names, copy_string((cast(*Compiler.Code_Ident) binary.right).name));
        case .IF;
            collect_members(value_in((cast(*Compiler.Code_If) node).then_block), names);
            collect_members(value_in((cast(*Compiler.Code_If) node).else_block), names);
    }
}

// The compiler shows a library as a PLACEHOLDER.
note_library :: (facts: *Facts, declaration: *Compiler.Code_Declaration, system: int) {
    if !declaration.expression || !declaration.enclosing_load return;
    if declaration.expression.kind != .PLACEHOLDER && declaration.expression.kind != .DIRECTIVE_LIBRARY return;
    f := file_of(facts, declaration);
    if !f return;
    key := place(declaration.l0, declaration.c0);
    _, before := table_find(*f.libraries, key);
    table_set(*f.libraries, key, before | system);
}

note_header :: (facts: *Facts, header: *Compiler.Code_Procedure_Header) {
    if header.name && (header.procedure_flags & .MACRO) && !table_find_pointer(*facts.macros, header.name) table_add(*facts.macros, copy_string(header.name), true);
    if header.name && (header.procedure_flags & .MACRO) && begins_with(header.name, "operator") && header.enclosing_load && !is_standard(header.enclosing_load.fully_pathed_filename) facts.operator_macros = true;
    if !header.name || !header.enclosing_load || is_standard(header.enclosing_load.fully_pathed_filename) return;
    if !table_find_pointer(*facts.own, header.name) table_add(*facts.own, copy_string(header.name), true);
}

note_node :: (facts: *Facts, node: *Compiler.Code_Node, polymorphic: bool) {
    if node.kind != .RETURN && node.kind != .PROCEDURE_CALL && node.kind != .IF && node.kind != .CAST && node.kind != .BINARY_OPERATOR return;
    if !node.enclosing_load return;
    f := file_of(facts, node);
    if !f return;
    key := place(node.l0, node.c0);

    if node.kind == .BINARY_OPERATOR {
        binary := cast(*Compiler.Code_Binary_Operator) node;
        if binary.operator_type != .IS_NOT_EQUAL || !binary.left || !binary.left.type return;
        type := ifx is_float(binary.left.type) then Compared.FLOAT else .NO_FLOAT;
        // A distinct float may have operators of its own, and compares as a float without them.
        under := binary.left.type;
        while under && look(under).type == .VARIANT under = (cast(*Type_Info_Variant) look(under)).variant_of;
        if type == .NO_FLOAT && is_float(under) type = .UNKNOWN;
        found, before := table_find(*f.compared, key);
        table_set(*f.compared, key, ifx found && before != type then Compared.UNKNOWN else type);
        return;
    }

    if node.kind == .RETURN {
        arguments := (cast(*Compiler.Code_Return) node).arguments_unsorted;
        if arguments.count != 1 return;
        values := ifx polymorphic && arguments[0].expression.kind == .PROCEDURE_CALL then -1 else values_of(arguments[0].expression);
        // A polymorphic procedure is seen once for each instance, and other targets see it again. If they disagree, it isn't settled.
        found, before := table_find(*f.returns, key);
        if !found || before == 0 table_set(*f.returns, key, values);
        else if values && before != values table_set(*f.returns, key, -1);
        return;
    }

    if node.kind == .IF {
        if !((cast(*Compiler.Code_If) node).if_flags & .IS_IFX) return;
        type := "";
        if is_constant_integer(node) type = ifx polymorphic then "differs" else number_type(node.type);
        found, before := table_find(*f.ifxes, key);
        if found && before != type type = "differs";
        table_set(*f.ifxes, key, type);
        if type && !found {
            members: [..] string;
            collect_members(node, *members);
            if members table_set(*f.ifx_members, key, members);
        }
        return;
    }

    if node.kind == .CAST {
        source := (cast(*Compiler.Code_Cast) node).expression.type;
        if !node.type || look(node.type).type != .TYPE || !source return;
        found, before := table_find(*f.type_casts, key);
        table_set(*f.type_casts, key, source.type == .POINTER || (found && before));
        return;
    }

    call := cast(*Compiler.Code_Procedure_Call) node;
    called := call.resolved_procedure_expression;
    if !called || called.kind != .PROCEDURE_HEADER || !called.enclosing_load return;
    note_header(facts, cast(*Compiler.Code_Procedure_Header) called);
    if (cast(*Compiler.Code_Procedure_Header) called).procedure_flags & .MACRO table_set(*f.macro_calls, key, true);
    standard := is_standard(called.enclosing_load.fully_pathed_filename);
    table_set(*f.calls, key, ifx standard then copy_string((cast(*Compiler.Code_Procedure_Header) called).name) else "");
}

// How many values an expression gives where several are allowed. 0: the compiler doesn't say.
values_of :: (node: *Compiler.Code_Node) -> int {
    if !node return 0;
    if node.kind != .PROCEDURE_CALL {
        if node.kind == .IF || node.kind == .DIRECTIVE_RUN || node.kind == .DIRECTIVE_INSERT return 0;
        return 1;
    }
    callee := (cast(*Compiler.Code_Procedure_Call) node).procedure_expression;
    if callee && callee.type && look(callee.type).type == .PROCEDURE return max((cast(*Type_Info_Procedure) look(callee.type)).return_types.count, 1);
    return 0;
}

// Is it an integer that is known while compiling, and an s64 when nothing around it says otherwise? `3`, `1 << N`, `size_of(T)`, an `ifx` between such. Not
// `TYPED: u8 : 3` or `cast(u8) 3`, which have their type on both compilers.
// A constant of a struct or a module, as in `E.X`, counts here: its node doesn't say what type it was declared with. `ifx_type` looks for its declaration.
is_constant_integer :: (node: *Compiler.Code_Node) -> bool {
    if !node return false;
    if node.kind == {
        case .LITERAL;
            literal := cast(*Compiler.Code_Literal) node;
            return literal.value_type == .NUMBER && !(literal.value_flags & .FLOAT);
        case .IDENT;
            declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
            if !declaration || !(declaration.flags & .IS_CONSTANT) return false;
            if declaration.expression && !declaration.type_inst return is_constant_integer(declaration.expression);   // one inside a procedure
            return declaration.type_inst && number_type(declaration.type_inst.result) == "s64";
        case .UNARY_OPERATOR;
            operator_type := cast(s32) (cast(*Compiler.Code_Unary_Operator) node).operator_type;
            if operator_type != #char "-" && operator_type != #char "~" && operator_type != #char "+" return false;
            return is_constant_integer((cast(*Compiler.Code_Unary_Operator) node).subexpression);
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if cast(s32) binary.operator_type == #char "." return is_namespace(binary.left) && (!node.type || look(node.type).type == .INTEGER || look(node.type).type == .FLOAT);
            for string.["+", "-", "*", "/", "%", "|", "&", "^"] if cast(s32) binary.operator_type == it[0] return is_constant_integer(binary.left) && is_constant_integer(binary.right);
            if binary.operator_type == .SHIFT_LEFT || binary.operator_type == .SHIFT_RIGHT return is_constant_integer(binary.left) && is_constant_integer(binary.right);
            return false;
        case .PROCEDURE_CALL;
            callee := (cast(*Compiler.Code_Procedure_Call) node).procedure_expression;
            return callee && callee.kind == .IDENT && (cast(*Compiler.Code_Ident) callee).name == "size_of";
        case .IF;
            branch := cast(*Compiler.Code_If) node;
            if !(branch.if_flags & .IS_IFX) return false;
            return is_constant_integer(value_in(branch.then_block)) && (!branch.else_block || is_constant_integer(value_in(branch.else_block)));
    }
    return false;
}

// The value of an `ifx`'s branch, which may come as a block with one statement.
value_in :: (block: *Compiler.Code_Block) -> *Compiler.Code_Node {
    if !block return null;
    if block.kind != .BLOCK return block;
    return ifx block.statements.count == 1 then block.statements[0] else null;
}

// `E` or `M.E`: a type or a module, not a value.
is_namespace :: (node: *Compiler.Code_Node) -> bool {
    if !node return false;
    if node.kind == .BINARY_OPERATOR {
        binary := cast(*Compiler.Code_Binary_Operator) node;
        return cast(s32) binary.operator_type == #char "." && is_namespace(binary.left);
    }
    if node.kind != .IDENT return false;
    declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
    return declaration && (declaration.flags & .IS_CONSTANT) != 0;
}

// A copy of the type, for reading. Jacket 0.45.0 sometimes hands out one in memory that isn't there any more, as that of a local struct's name in sqlite/orm/tests/transaction_check.jai:282, and reading it
// ends the run. So the bytes go through a pipe: writing what isn't there only fails, and the copy is then `void`, about which no rule says anything. On Windows it's the type itself.
look :: (info: *Type_Info) -> *Type_Info {
    if !info return null;
    #if OS == .WINDOWS return info;
    else {
        key := cast,force(s64) info;
        found, copy := table_find(*copied_types, key);
        if found return copy;
        if !types_pipe[1] && Posix.pipe(*types_pipe) != 0 return info;
        copy = cast(*Type_Info) alloc(LARGEST_TYPE);
        memset(copy, 0, LARGEST_TYPE);
        count := Posix.write(types_pipe[1], info, xx LARGEST_TYPE);
        if count <= 0 || Posix.read(types_pipe[0], cast(*u8) copy, xx count) != count copy.type = .VOID;
        table_set(*copied_types, key, copy);
        return copy;
    }
}

LARGEST_TYPE :: #run max(max(max(size_of(Type_Info_Struct), size_of(Type_Info_Procedure)), max(size_of(Type_Info_Enum), size_of(Type_Info_Array))), size_of(Type_Info_Variant));

#if OS != .WINDOWS {
    copied_types: Table(s64, *Type_Info);   // of the program that is being compiled
    types_pipe: [2] s32;
}

number_type :: (info: *Type_Info) -> string {
    if !look(info) return "other";
    if look(info).type == .INTEGER {
        signed := (cast(*Type_Info_Integer) look(info)).signed;
        if look(info).runtime_size == {
            case 1; return ifx signed then "s8"  else "u8";
            case 2; return ifx signed then "s16" else "u16";
            case 4; return ifx signed then "s32" else "u32";
            case 8; return ifx signed then "s64" else "u64";
        }
    }
    if look(info).type == .VARIANT return "distinct";
    if look(info).type == .FLOAT return ifx look(info).runtime_size == 4 then "float32" else "float64";
    return "other";
}

// ---- Integers that become floats ----

is_float :: (info: *Type_Info) -> bool { return look(info) && look(info).type == .FLOAT; }
is_integer_type :: (info: *Type_Info) -> bool { return look(info) && look(info).type == .INTEGER; }

// What an expression is by itself, by the official compiler's rules. `node.type` is what Jacket made of it, for the place it's in.
Nature :: enum u8 {
    OTHER;     // not a number, or not known
    FLOAT;
    PLAIN;     // a number such as 3, which becomes what is wanted
    AUTO;      // `xx a` alone, which does so too
    INTEGER;
}

note_polymorphic :: (facts: *Facts, node: *Compiler.Code_Node) {
    f := file_of(facts, node);
    if !f return;
    from, to := place(node.l0, node.c0), place(node.l1, node.c1);
    for f.polymorphic if it.from == from && it.to == to return;   // another target or program has it too
    array_add(*f.polymorphic, .{from, to});
}

// Looks at what can hold an integer directly, where a float is wanted.
note_numbers :: (facts: *Facts, node: *Compiler.Code_Node, system: int) {
    if node.kind == {
        case .PROCEDURE_CALL;
            for (cast(*Compiler.Code_Procedure_Call) node).arguments_unsorted note_wanted(facts, it.expression, system);
        case .RETURN;
            for (cast(*Compiler.Code_Return) node).arguments_unsorted note_wanted(facts, it.expression, system);
        case .DECLARATION;
            declaration := cast(*Compiler.Code_Declaration) node;
            if declaration.type_inst note_wanted(facts, declaration.expression, system);
            else note_long_numbers(facts, declaration.expression);
            if declaration.type_inst note_default(facts, declaration.expression, declaration.type_inst.result, system);
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            sign := Compiler.operator_to_string(binary.operator_type);
            if sign == {
                case "="; note_wanted(facts, binary.right, system);
                case "<"; #through;
                case ">"; #through;
                case "<="; #through;
                case ">="; #through;
                case "=="; #through;
                case "!=";
                    note_wanted(facts, binary.left, system, compared = true);
                    note_wanted(facts, binary.right, system, compared = true);
            }
        case .LITERAL;
            literal := cast(*Compiler.Code_Literal) node;
            if literal.value_type == .STRUCT && literal.struct_literal_info {
                // `name = value` comes as its own node, and is seen by itself.
                for literal.struct_literal_info.arguments note_wanted(facts, it, system);
                if !literal.struct_literal_info.arguments.count && literal.type && look(literal.type).type == .ARRAY && (cast(*Type_Info_Array) look(literal.type)).array_type != .VIEW {
                    f := file_of(facts, node);
                    if f table_set(*f.array_literals, place(node.l0, node.c0), true);
                }
            }
            if literal.value_type == .ARRAY && literal.array_literal_info for literal.array_literal_info.array_members note_wanted(facts, it, system);
    }
}

Integer_Part :: struct { node: *Compiler.Code_Node; number: Number; }

note_wanted :: (facts: *Facts, node: *Compiler.Code_Node, system: int, compared := false) {
    if !node || !is_float(node.type) || !node.enclosing_load return;
    if !compared note_long_numbers(facts, node);
    // An s64 does become a float64: soxr/examples/hello.jai:18 passes there with one as an argument (round 9). But in a comparison, Jacket's float64 may be a float32 there.
    if !compared && look(node.type).runtime_size == 8 return;
    parts: [..] Integer_Part;
    parts.allocator = temp;
    if nature_of(node, *parts) != .INTEGER return;
    f := file_of(facts, node);
    if !f return;
    for parts {
        number := it.number;
        number.type = number_type(it.node.type);
        number.systems = system;
        key := place(it.node.l0, it.node.c0);
        found, before := table_find(*f.numbers, key);
        number.systems |= before.systems;
        if found && before.type != number.type number.type = "differs";
        table_set(*f.numbers, key, number);
    }
}

// The default value of a member or a parameter. There the compiler shows what each part is by itself, so an integer is one where `wanted` is a float.
note_default :: (facts: *Facts, node: *Compiler.Code_Node, wanted: *Type_Info, system: int) {
    if !node || !wanted || !node.enclosing_load return;
    f := file_of(facts, node);
    if !f return;
    key := place(node.l0, node.c0);
    if node.kind == .LITERAL {
        literal := cast(*Compiler.Code_Literal) node;
        if literal.value_type == .STRUCT && literal.struct_literal_info && !literal.type {
            arguments := literal.struct_literal_info.arguments;
            if look(wanted).type == .ARRAY && !arguments.count && (cast(*Type_Info_Array) look(wanted)).array_type != .VIEW table_set(*f.array_literals, key, true);
            if look(wanted).type != .STRUCT return;
            info := cast(*Type_Info_Struct) look(wanted);
            if info.textual_flags & .UNION note(*f.values, *f.values.union_literals, key, true);
            for arguments {
                if it.kind == .BINARY_OPERATOR && cast(s32) (cast(*Compiler.Code_Binary_Operator) it).operator_type == #char "=" {
                    named := cast(*Compiler.Code_Binary_Operator) it;
                    if named.left && named.left.kind == .IDENT note_default(facts, named.right, member_type(info, (cast(*Compiler.Code_Ident) named.left).name), system);
                } else if it_index < info.members.count note_default(facts, it, info.members[it_index].type, system);
            }
        }
        if literal.value_type == .ARRAY && literal.array_literal_info && look(wanted).type == .ARRAY {
            for literal.array_literal_info.array_members note_default(facts, it, (cast(*Type_Info_Array) look(wanted)).element_type, system);
        }
        return;
    }
    if number_type(wanted) != "float32" || !is_integer_type(node.type) || is_constant_number(node) return;
    number: Number;
    number.type = "float32";
    number.systems = system;
    number.form = ifx node.kind == .IDENT || node.kind == .PROCEDURE_CALL || node.kind == .CAST || is_member(node) then .SIMPLE else .COMPOUND;
    found, before := table_find(*f.numbers, key);
    number.systems |= before.systems;
    if found && before.type != number.type number.type = "differs";
    table_set(*f.numbers, key, number);
}

is_member :: (node: *Compiler.Code_Node) -> bool { return node.kind == .BINARY_OPERATOR && cast(s32) (cast(*Compiler.Code_Binary_Operator) node).operator_type == #char "."; }

// `3`, `-3` or `1 + 2`: no name in it, so it becomes what is wanted.
is_constant_number :: (node: *Compiler.Code_Node) -> bool {
    if !node return false;
    if node.kind == .LITERAL return true;
    if node.kind == .UNARY_OPERATOR return is_constant_number((cast(*Compiler.Code_Unary_Operator) node).subexpression);
    if node.kind != .BINARY_OPERATOR || is_member(node) return false;
    return is_constant_number((cast(*Compiler.Code_Binary_Operator) node).left) && is_constant_number((cast(*Compiler.Code_Binary_Operator) node).right);
}

LARGEST_EXACT :: 1 << 24;   // a float32 holds every integer up to it

is_single_constant :: (node: *Compiler.Code_Node) -> bool { return node.kind != .BINARY_OPERATOR || is_member(node); }

// Only numbers and constants? Adds the constants' names, and says if a number is too large for a float32.
is_of_constants :: (node: *Compiler.Code_Node, names: *[..] string, literals_fit: *bool) -> bool {
    if !node return false;
    if node.kind == {
        case .LITERAL;
            literal := cast(*Compiler.Code_Literal) node;
            if literal.value_type != .NUMBER return false;
            // An integer that Jacket has made a float may be in either member.
            value := ifx is_float(node.type) then literal._float64 else cast(float64) literal._s64;
            if value > LARGEST_EXACT || value < -LARGEST_EXACT literals_fit.* = false;
            return true;
        case .IDENT;
            declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
            if !declaration || !(declaration.flags & .IS_CONSTANT) return false;
            array_add(names, copy_string(declaration.name));
            return true;
        case .UNARY_OPERATOR; return is_of_constants((cast(*Compiler.Code_Unary_Operator) node).subexpression, names, literals_fit);
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if is_member(node) {
                if !is_namespace(binary.left) || !binary.right || binary.right.kind != .IDENT return false;
                array_add(names, copy_string((cast(*Compiler.Code_Ident) binary.right).name));
                return true;
            }
            if !is_of_constants(binary.left, names, literals_fit) return false;
            return is_of_constants(binary.right, names, literals_fit);
    }
    return false;
}

// Adds the integers in it that Jacket turns into floats.
nature_of :: (node: *Compiler.Code_Node, parts: *[..] Integer_Part) -> Nature {
    if !node || !is_float(node.type) return .OTHER;
    integer :: (form: type_of(Number.form), member := "") -> Nature #expand {
        array_add(parts, .{node, .{form = form, member = member}});
        return .INTEGER;
    }
    if node.kind == {
        case .LITERAL;
            return ifx (cast(*Compiler.Code_Literal) node).value_flags & .FLOAT then Nature.FLOAT else .PLAIN;
        case .IDENT;
            declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
            if !declaration {
                type := type_without_declaration(cast(*Compiler.Code_Ident) node);
                if is_integer_type(type) return integer(.SIMPLE);
                return ifx is_float(type) then Nature.FLOAT else .OTHER;
            }
            type := declaration.type;
            if declaration.type_inst && declaration.type_inst.result type = declaration.type_inst.result;
            constant := (declaration.flags & .IS_CONSTANT) != 0;
            if is_integer_type(type) || constant && declaration.expression && !declaration.type_inst && is_constant_integer(declaration.expression) return integer(.SIMPLE);
            return ifx is_float(type) then Nature.FLOAT else .OTHER;
        case .PROCEDURE_CALL;
            callee := (cast(*Compiler.Code_Procedure_Call) node).procedure_expression;
            if !callee return .OTHER;
            if callee.kind == .IDENT && (cast(*Compiler.Code_Ident) callee).name == "size_of" return integer(.SIMPLE);
            if !callee.type || look(callee.type).type != .PROCEDURE return .OTHER;
            returns := (cast(*Type_Info_Procedure) look(callee.type)).return_types;
            if returns.count && is_integer_type(returns[0]) return integer(.SIMPLE);
            return .FLOAT;
        case .CAST;
            conversion := cast(*Compiler.Code_Cast) node;
            if conversion.cast_flags & .IS_AUTO {
                array_add(parts, .{node, .{form = .AUTO}});
                return .AUTO;
            }
            if conversion.target_type && is_integer_type(conversion.target_type.result) return integer(.SIMPLE);
            return .FLOAT;
        case .UNARY_OPERATOR;
            inner := (cast(*Compiler.Code_Unary_Operator) node).subexpression;
            if !inner return .OTHER;
            if is_integer_type(inner.type) return integer(.SIMPLE);
            if inner.type && look(inner.type).type == .POINTER return ifx is_integer_type((cast(*Type_Info_Pointer) look(inner.type)).pointer_to) then integer(.SIMPLE) else .FLOAT;
            return nature_of(inner, parts);
        case .IF;
            branch := cast(*Compiler.Code_If) node;
            value := value_in(branch.then_block);
            if (branch.if_flags & .IS_IFX) && value && is_integer_type(value.type) return integer(.COMPOUND);
            return .OTHER;
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if !binary.left || !binary.right return .OTHER;
            sign := Compiler.operator_to_string(binary.operator_type);
            if sign == "." {
                name := ifx binary.right.kind == .IDENT then (cast(*Compiler.Code_Ident) binary.right).name else "";
                type := binary.left.type;
                if type && look(type).type == .POINTER type = (cast(*Type_Info_Pointer) look(type)).pointer_to;
                if type && (look(type).type == .ARRAY || look(type).type == .STRING) return integer(.SIMPLE);   // `count`
                if type && look(type).type == .STRUCT && !is_namespace(binary.left) {
                    member := member_type(cast(*Type_Info_Struct) look(type), name);
                    if is_integer_type(member) return integer(.SIMPLE);
                    return ifx is_float(member) then Nature.FLOAT else .OTHER;
                }
                if is_namespace(binary.left) return integer(.SIMPLE, copy_string(name));
                return .OTHER;
            }
            if sign == "[]" {
                type := binary.left.type;
                if type && look(type).type == .ARRAY return ifx is_integer_type((cast(*Type_Info_Array) look(type)).element_type) then integer(.SIMPLE) else .FLOAT;
                if type && look(type).type == .POINTER return ifx is_integer_type((cast(*Type_Info_Pointer) look(type)).pointer_to) then integer(.SIMPLE) else .FLOAT;
                return ifx type && look(type).type == .STRING then integer(.SIMPLE) else .OTHER;
            }
            if is_integer_type(binary.left.type) && is_integer_type(binary.right.type) return integer(.COMPOUND);
            first_part := parts.count;
            left, right := nature_of(binary.left, parts), nature_of(binary.right, parts);
            if left == .OTHER || right == .OTHER return .OTHER;
            if left == .FLOAT || right == .FLOAT return .FLOAT;
            if left == .PLAIN && right == .PLAIN return .PLAIN;
            // Jacket works out an expression of constants before it makes it a float, and one cast inside would round a number earlier. With one sign between two numbers that a float32 holds, that's the same.
            names: [..] string;
            literals_fit := true;
            if is_of_constants(node, *names, *literals_fit) {
                one_sign := is_single_constant(binary.left) && is_single_constant(binary.right);
                if one_sign && literals_fit for first_part..parts.count-1 parts.*[it].number.exact = names;
                else { parts.count = first_part; array_add(parts, .{node, .{form = .COMPOUND}}); }
            }
            return .INTEGER;   // also `xx a * 3`: beside a plain number, it stays an integer
    }
    return .OTHER;
}

// ---- Numbers that are a float64 there ----

// In `a * 4294967296.0`, where `a` is a float32 and nothing casts the result. The rule looks at how the number is written.
note_long_numbers :: (facts: *Facts, node: *Compiler.Code_Node) {
    if !node || number_type(node.type) != "float32" || node.kind != .BINARY_OPERATOR return;
    binary := cast(*Compiler.Code_Binary_Operator) node;
    sign := Compiler.operator_to_string(binary.operator_type);
    if sign != "+" && sign != "-" && sign != "*" && sign != "/" return;
    note_long_side(facts, binary.left);
    note_long_side(facts, binary.right);
}

note_long_side :: (facts: *Facts, node: *Compiler.Code_Node) {
    if !node return;
    if node.kind != .LITERAL { note_long_numbers(facts, node); return; }
    if !node.enclosing_load || !((cast(*Compiler.Code_Literal) node).value_flags & .FLOAT) return;
    f := file_of(facts, node);
    if f table_set(*f.long_numbers, place(node.l0, node.c0), true);
}

// ---- Names that the compiler shows without their declaration ----

// `it`, and what comes through `using`, in the body that is being looked at.
Names :: struct {
    loops: [..] *Compiler.Code_For;
    used: [..] *Type_Info_Struct;
}

undeclared: *Names;

names_in :: (body: *Compiler.Code_Procedure_Body, nodes: [] *Compiler.Code_Node) -> Names {
    names: Names;
    names.loops.allocator = temp;
    names.used.allocator = temp;
    add :: (names: *Names, node: *Compiler.Code_Using, header: *Compiler.Code_Procedure_Header = null) {
        type := ifx node.expression then node.expression.type else null;
        if header && node.expression && node.expression.kind == .IDENT for header.arguments if it.name == (cast(*Compiler.Code_Ident) node.expression).name {
            type = it.type;
            if it.type_inst && it.type_inst.result type = it.type_inst.result;
        }
        if type && look(type).type == .POINTER type = (cast(*Type_Info_Pointer) look(type)).pointer_to;
        if type && look(type).type == .STRUCT array_add(*names.used, cast(*Type_Info_Struct) look(type));
    }
    for nodes {
        if it.kind == .FOR array_add(*names.loops, cast(*Compiler.Code_For) it);
        if it.kind == .USING add(*names, cast(*Compiler.Code_Using) it);
    }
    if body.header for body.header.parameter_usings add(*names, it, body.header);
    return names;
}

it_name    :: (loop: *Compiler.Code_For) -> string { return ifx loop.ident_it && loop.ident_it.name then loop.ident_it.name else "it"; }
index_name :: (loop: *Compiler.Code_For) -> string { return ifx loop.ident_it_index && loop.ident_it_index.name then loop.ident_it_index.name else "it_index"; }

// Null if it isn't clear.
type_without_declaration :: (node: *Compiler.Code_Ident) -> *Type_Info {
    if !undeclared return null;
    at := place(node.l0, node.c0);
    innermost: *Compiler.Code_For;
    for undeclared.loops {
        if at < place(it.l0, it.c0) || at > place(it.l1, it.c1) continue;
        if node.name != it_name(it) && node.name != index_name(it) continue;
        if !innermost || place(it.l0, it.c0) > place(innermost.l0, innermost.c0) innermost = it;
    }
    if innermost {
        if innermost.macro_expansion_procedure_call || !innermost.iteration_expression return null;   // a for_expansion can make them anything
        type := innermost.iteration_expression.type;
        index := node.name == index_name(innermost);
        if innermost.iteration_expression_right return ifx index then null else type;
        if !type || look(type).type != .ARRAY return null;
        if index return type_info(s64);
        return ifx innermost.for_flags & .POINTER then null else (cast(*Type_Info_Array) look(type)).element_type;
    }
    found: *Type_Info;
    for undeclared.used {
        member := member_type(it, node.name);
        if !member continue;
        if found && found != member return null;
        found = member;
    }
    return found;
}

// Also of a member that comes through a `using` in the struct.
member_type :: (info: *Type_Info_Struct, name: string) -> *Type_Info {
    for info.members if it.name == name return it.type;
    for info.members if it.flags & .USING {
        type := it.type;
        if type && look(type).type == .POINTER type = (cast(*Type_Info_Pointer) look(type)).pointer_to;
        if !type || look(type).type != .STRUCT continue;
        found := member_type(cast(*Type_Info_Struct) look(type), name);
        if found return found;
    }
    return null;
}
