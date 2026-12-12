// The rules. Each is one difference between the compilers that a probe on the official compiler has shown. "Entry" is an entry of
// docs/OFFICIAL_JAI_COMPATIBILITY.md, "item" a line of its "A list of claimed differences, checked", and names such as
// diff_return_forward_* are probes in tests/official, whose results are in its README. Both are on ci/probes-6 until they reach trunk.

Rule :: enum u8 {
    // `#assert(condition, "message")` -> `#assert condition "message"`. Item 1.1: the official compiler says "Comma-separated
    // expressions in an impermissible place." The result is diff_assert_parens_official_form.
    // By tokens: an #assert outside a procedure isn't in the compiler's messages, and one inside is the same node in both forms.
    ASSERT_MESSAGE;

    // `return f();` that forwards several values -> `a, b := f(); return a, b;`. Item 2.1: "Not enough return values: Wanted 2, got
    // 1." The result is diff_return_forward_official_form.
    // By the compiler where it checked the code: it knows what the call returns. Elsewhere (a branch of #if for a system it wasn't asked
    // about, or no facts at all) a procedure that returns several values, none with a default, settles it: a single call there can
    // only be forwarding. With defaults the call may return just one, which is fine on both, so it's reported instead.
    // The new variables live until the procedure's `defer`s have run, so what those read by name mustn't find them. A macro called before can leave a `defer` too. So
    // they're called `result` or what the procedure names its results only where the compiler shows that nothing of the kind is there. Elsewhere it's
    // `forwarded_result`, and if the file has that anywhere, in a string even, it's reported.
    RETURN_FORWARD;

    // A variadic parameter on a `#c_call` procedure with a body: reported. Item 4.1: "#c_call procedures cannot take varargs unless they are
    // #foreign or #elsewhere (for now)." diff_c_call_any_official_form drops `#c_call`, which changes the calling
    // convention, so no edit is right in general. `#foreign` ones work on both (diff_c_call_any_foreign_form).
    C_CALL_VARARGS;

    // `#align 8` on a field or variable of a written-out procedure type -> removed. Item 5.1: "Invalid directive in procedure header." The
    // result is diff_align_proc_field_official_form: a pointer is 8-byte aligned by itself on the 64-bit systems this
    // repository targets, so nothing moves. Another alignment, or `#no_padding` around it, is reported: there the layout would change.
    // By tokens: the official compiler rejects how it's written, not what it means (an alias of a procedure type is another matter).
    PROCEDURE_ALIGN;

    // `#scope_file`, `#scope_module` or `#scope_export` in an `#expand` body -> removed. Items 5.2 and 13.2: "Scope directives
    // can only be used at toplevel." The results are diff_scope_file_expand_official_form and diff_scope_file_for_expansion_official_form.
    // Jacket ignores the directive there (its body lowering has an empty case for it), so nothing changes.
    // By tokens: the place is the whole rule, and the directive is gone from the tree of a macro in an #if that isn't taken.
    SCOPE_IN_MACRO;

    // `#module_parameters` inside `#if` or another block: reported. Item 9.1: it "can only be used in the toplevel scope of a module".
    // diff_module_params_if_official_form has it at the top level, where it no longer depends on the condition. Whether that's
    // right is for a person to say.
    MODULE_PARAMETERS_PLACE;

    // `NewArray(n, T, initialized = x)` -> `NewArray(n, T, x)`, and `New(T, initialized = x)` -> `New(T, x)`. Item 13.3 and entry 26:
    // "Argument name 'initialized' (number 3) is not found in the procedure being called." The results are diff_new_array_official_form and
    // new_positional_false. In Jacket's `NewArray`, `initialized` is a deprecated last parameter that means the same as the third.
    // By the compiler: only it knows whether the procedure called is the standard library's. Code it didn't check is reported.
    NEW_INITIALIZED;

    // `#system_library "m"` -> `"libm"`, for the names the official compiler was seen to load (see LIBRARY_NAMES), where the code can be
    // compiled for Linux or macOS. Entry 18: "m: cannot open shared object file". The results are link_* and libname_*.
    // Other names without `lib` are reported on Linux, and on macOS if they can't be a framework's.
    // By tokens, with the conditions of the `#if`s around it, because the compiler only shows the branch it takes. Facts add which
    // systems load the file at all.
    LIBRARY_NAME;

    // The generated layout checks, `#assert(offset_of(T, "a") == 8);` with `size_of` and `align_of` -> one line a struct, `#run check_layout(...)`, and a
    // helper at the end of the file. Round 6, question layout_directives: "Undeclared identifier 'offset_of'.", and the same for `align_of`.
    // The helper asks `type_info` for `members`, `offset_in_bytes` and `runtime_size`, and checks with `assert` in `#run`, as the checks do that
    // the official compiler's own Bindings_Generator writes (round 6, generated/ebur128 and generated/sherpa-onnx). Round 7: questions layout_helper and
    // layout_helper_wrong_offset_reject pass, and sherpa-onnx, ebur128 and blake3 type-check with it. There's no alignment in
    // `type_info`, so it's read off where the struct starts after a single byte. Any other use of the two is reported.
    // By tokens: the checks stand outside procedures, where the compiler shows nothing, and the form is always the same.
    // Only for structs and unions that stand in the same file, and their own members. `align_of` an enum or a number, and a member that comes through `using`, are reported.
    LAYOUT_CHECK;

    // `return ifx c then 2 else 0;` from a procedure that returns a u8 -> `return ifx c then cast(u8) 2 else 0;`. An `ifx` between integer constants is an s64 on the
    // official compiler, wherever it stands, and an s64 doesn't become a smaller or an unsigned integer by itself. Jacket gives the constants the type the
    // place wants, or the one beside them. "Number signedness mismatch. Type wanted: u8; type given: s64.": in a return (round 7, question ifx_literals), in
    // `type: u32 = ifx ...` (round 7, midi/ump.jai:103), and in `w |= ... | (ifx ...)` (round 6, midi/ump.jai:291). With a cast of the first value it passes:
    // `(ifx m.detach then cast(u32) 2 else 0)` in midi/ump.jai:291 (round 8). The second is cast too unless it's a plain number, and each `ifx` inside another has its own.
    // By the compiler, which knows what is a constant, and the type Jacket gave the `ifx`. Where it wasn't asked, what looks like constants in the text is reported, and so
    // is a polymorphic body, where the type differs. Where a float or a distinct type is wanted, it's reported: no probe has tried one.
    IFX_LITERALS;

    // `x != x`, the test for NaN -> `!(x == x)`. Round 8, probes nan_from_bits_float64 and the other nan_* ones that compare at run time: with a NaN, `x != x` is false as a
    // value ("x!=x false, if x!=x true, x==x false, !(x==x) true"). Both compilers agree on the result, which is the same as `x != x` for everything but a NaN.
    // It's done where it stands as a condition of its own too: that's right there, and needed beside `&&` and `||` (round 12, probes nan_form_not_equal_*).
    // Only a whole operand against an equal one, of names, members, indexes, numbers, casts and arithmetic. With a call in it, which may do something each time, it's reported.
    // The result is right wherever it stands: as a value, as a condition of its own, and beside `&&` and `||` (rounds 8 and 11, probes nan_*). `x == x` by itself isn't: as a whole condition it's true with a NaN
    // (round 11, probe nan_form_itself). That and the other comparisons of floats are reported, by what stands in values.jai.
    // `<`, `<=`, `>` and `>=` with a NaN are right there only as the whole condition of an `if`, `while` or `ifx`. As values, beside `&&` and `||`, and after `!` they come out true
    // (round 9, probes nan_condition_*). They aren't changed, and are SOME_VALUES: nearly every such comparison never sees a NaN.
    // By tokens for the form, and the compiler for the type: only for floats. A struct may have a `!=` and a `==` of its own, which needn't be opposites. So a polymorphic
    // procedure is reported, and so is all code that the compiler wasn't asked about.
    NAN_COMPARISON;

    // `cast(Type) info` from a `*Type_Info`: reported. Round 6, generator/compare.jai:137: "Invalid cast." "Source type is *Type_Info." What works on both is
    // `(cast(*Type) *info).*`, where `info` is a variable (round 7, probe type_from_type_info). It needs something with an address, and whether a parameter has one
    // there isn't known, so a person writes it. By the compiler, which knows what is cast: from a Type it's fine.
    TYPE_CAST;

    // "`return x;" -> `return,invoker x;`. Round 6, question return_backtick: "Backticked return is deprecated and will be removed soon. Please use return,invoker
    // instead." libs/midi/smf.jai uses the result, and its tests pass there. By tokens.
    BACKTICKED_RETURN;

    // `on_chunk: type_of(on_chunk);` as a member of a struct, where the name is meant to be the parameter's outside: reported. Round 7, sherpa-onnx/module.jai:933:
    // "The program contains circular dependencies. Cycle: declaration of 'on_chunk'". Jacket finds the outer one. A constant for the type before
    // the struct, or another name for the member, avoids it, but neither has been tried there. By tokens.
    CIRCULAR_TYPE_OF;

    // A format string with more `%` than arguments: reported. Round 6, probe ws_memory: "Incorrect number of arguments supplied to 'tprint': The format
    // string requires 3 arguments, but 1 argument is given." `%%` is two of them, on both compilers; Jacket only warns, and prints the rest. `\%` is a percent sign on
    // both (round 7, probe print_percent), but whether that or an argument was meant is for a person to say. Only `tprint` was shown, so the others of its family are reported as not tried.
    // By the compiler for whose procedure it is, and tokens for the string.
    FORMAT_ARGUMENTS;

    // `A = 0;` in an enum -> `A :: 0;`. Round 9, chromaprint/module.jai:30: "Loose data assignments are not currently supported at global scope." The enums of the raw modules
    // have `::`, and those of ebur128, opus and others pass there. By tokens.
    ENUM_VALUE;

    // A member of an enum or a struct with the name of a keyword: reported, because whoever uses it has to change too. Round 9: `continue ::` in zstd/c/module.jai:1046, "the text to the left
    // of the : is a reserved word that cannot be used for a variable name", and `case ::` in kbtextshape/c/module.jai:3702. The other keywords are reported as not tried. By tokens.
    RESERVED_NAME;

    // A parameter named like its type, `(_context: *_context)`: reported. Round 9, miniaudio/c/module.jai:76: "Attempt to use a value inside its own declaration." Another name
    // is for a person or a generator to choose: calls may name the argument. A member, a variable in a procedure or a result like that is reported as not tried. By tokens.
    NAMED_LIKE_TYPE;

    // `#modify` on a struct that can refuse its arguments: reported. Round 9, dsp/complex.jai:14: where an overload's parameter is `Complex(T)` and T doesn't suit, the compile ends with "#modify
    // returned false", instead of going on to the next overload as on Jacket. Whether something leads there isn't known from the struct. By tokens.
    STRUCT_MODIFY;

    // An integer that Jacket turns into a float by itself -> with a cast. Round 9: the constant `RATE :: 44100` as a float32 argument (soloud/tests/render.jai:619), `n > RATE / 2` between an s64 and
    // a float (dsp/examples/eq.jai:49), and `xx it * 3` for a float32 member (box2d/tests/api.jai:422), where `xx` doesn't look beyond the `*`: "Number mismatch. Type wanted:
    // float32; type given: s64." What passes there is arithmetic between an integer and a float, as `f / n` (opus, font and ebur128 have 50 such places), a plain number, a cast, and an s64 as a
    // float64 argument (soxr/examples/hello.jai:18). The cast is to the type that
    // Jacket gives the integer, so nothing changes there. In an expression of constants that's only so with one sign between two numbers that a float32 holds. Others are reported. By the compiler: only it has the types.
    INTEGER_TO_FLOAT;

    // `.{}` for an array of a fixed size: reported. Round 9, vst3/module.jai:87: "Unary struct literals only cast to array views". A variable without a value
    // is empty too. By the compiler.
    ARRAY_LITERAL;

    // A number with eight digits or more in float32 arithmetic, `x / 4294967296.0`: reported. Round 9, staffpad-timestretch/math.jai:172: the result is a float64 there, which doesn't become
    // the float32 that is wanted. Round 11, probes math_literals*: `type_of` says float32 for 0.1, 8388608.0, 1.0e10 and 1.0e-12, and float64 for 0.12345678, 16777216.0, 1000000000.0 and those with more digits. That
    // the number of digits is what counts is inferred. By the compiler for what is a float32, and tokens for the digits.
    LONG_NUMBER;

    // `#if #exists(NAME) { ... } else { #import "Atomics"; }` at file level, where the import brings names into the scope that is asked about: reported. Round 9, realtime/atomics.jai:20: "blocked by
    // an inserter that could not complete", and then nothing from Basic was found in the module. That the import is the reason is how the message was read. No probe has shown it. By tokens.
    EXISTS_IMPORT;

    // A name that users of a module see, and that one of the standard modules there has too: reported. Round 9, dsp/examples/filter_response.jai: "Redeclaration of 'Complex'", with `#import "Math"` beside
    // `#import "dsp"`. By tokens. Only for the names that a round has shown.
    SHARED_NAME;

    // `cast(u32) E.A | cast(u32) E.B` -> `(cast(u32) E.A) | cast(u32) E.B`. A cast takes in the `|` and `<<` that follow, on both compilers: there the enum then meets an integer. Round 11, probes
    // joined_flags_*, and git2/module.jai:1690: "Type mismatch. Type wanted: transport_flags; type given: u32." The result passes there (same probes). It's only done where the
    // brackets change neither value nor type: with the bits and signs that note_reach asks for, one sign in the whole row, and nothing beside it that could bind to a part. Elsewhere it's reported.
    // `&`, `^`, `>>` and `<<` are taken in too, and `%`, `+`, `-`, `*` and `/` aren't, on both (round 12, probe cast_reach). So nothing else differs.
    // `cast(u64) a << 9` with a u8: the shift comes first, in 8 bits, on both (probe cast_before_shift gives 0). It's reported, as hardly anybody means that.
    // By the compiler for the types, and tokens for the brackets.
    CAST_REACH;

    // `NAME :: #ifx WIN then "a" else "b";` outside a procedure -> `#if WIN { NAME :: "a"; } else { NAME :: "b"; }`. Round 11, git2/tests/support/module.jai:211: "Internal compiler error: '#ifx' is not
    // yet supported in non-imperative scopes." The result is what many libraries have that compile there. Anything but such a constant is reported. By tokens.
    STATIC_IFX;

    // `#run` or `#assert` among the parameters or results of a procedure, as `-> Id(T, #run key_type(T))`: reported. Round 11, sqlite/orm/crud.jai:37: "#run and #assert are not currently supported inside
    // argument or return blocks." Among a struct's parameters nobody has tried. By tokens.
    RUN_IN_HEADER;

    // A constant that isn't one there: reported. `STATIC :: cast(destructor_type) null;`, to a procedure type (round 11, sqlite/c/module.jai:356, and probe constant_procedure_minus_one), and
    // `MAX :: cast(s32) (ifx A < 30 then A else 30);` (round 10, zstd/module.jai): "Declaration claims to be constant, but uses an expression that is not constant." Null of another pointer type, and an `ifx`
    // without a cast, are reported as not tried. By tokens, and the compiler for what is a procedure type.
    CONSTANT_VALUE;

    // `@json(rename="my key")`: reported. Round 11, sqlite/orm/json/tests/json.jai:547 and probe note_quoted_text: "Newline in string constant!" A note ends at the first space. By tokens.
    NOTE_WITH_SPACE;

    // A name with letters that aren't ASCII: reported, once a file. Round 11, sqlite/tests/files.jai:175: "Unable to parse a statement here." By tokens.
    FOREIGN_NAME;

    // `-9223372036854775808` -> `(-9223372036854775807 - 1)`. Round 11, ffmpeg/c/module.jai:18: "the bounds check failed. Number must be in [-9223372036854775808, 9223372036854775807], but it was
    // 9223372036854775808": the number is checked before its minus. The result passes (round 12, probe lowest_s64_subtracted). By tokens.
    SMALLEST_NUMBER;

    // `for_expansion :: (e: Each($T), ...)`, by value, where the struct has parameters: reported. Round 11, probe code_struct_parameter: "Mismatching levels of indirection. Type wanted: Each(...); type given:
    // *Each(...)". For a struct without parameters it's fine (midi, lv2, tree-sitter and uniform), and for one whose parameters aren't named in the list, as `(r: Loudness_Readings, ...)` (ebur128's
    // tests/ebu_3341.jai). By tokens.
    EXPANSION_BY_VALUE;

    // `#if INFO.type == .STRUCT`, where INFO is a type's info: reported. Round 11, probe poly_recursive_insert: "Condition of #if is not constant". `KIND :: #run ...;` and `#if KIND == ...` work (probe
    // poly_kind_from_run). `#if type_info(T).type` directly wasn't tried by itself, and is the same question. By tokens.
    STATIC_TYPE_INFO;

    // `#asm { xgetbv high, low, index; }`: reported. Round 11, faust/target.jai:120: "Form 'gpr, gpr, gpr' was provided, but expected 'gpr.d, gpr.a, gpr.c'." Other instructions that fix their registers are
    // reported as not tried. By tokens.
    FIXED_REGISTERS;

    // A parameter of type `Outer(Inner(T))`: reported. Round 10, dsp: a call with such a one wasn't matched, "Type wanted: Dsp_Frames; type given: Dsp_Complex(T=float64)". That the type in the type is the
    // reason is inferred. By tokens.
    NESTED_PARAMETERS;

    // `cast,force(u32) f`, between a float and an integer: reported. Round 11, llvm-faust/tests/builders.jai:300: it gives 0 for 0.1, where Jacket takes the bits. It converts the number (round 12, probe cast_force_float: 2 for 2.5). `(cast(*u32) *f).*`
    // takes the bits on both (probes nan_*), but needs a variable. By the compiler.
    FORCED_FLOAT;

    // A float32 constant that becomes a float64, as `N : float32 : 0.1; x: float64 = N;`: reported. Round 11, probe math_float32_constants: it's the float64 nearest to 0.1 there, and on Jacket the float32's
    // value. Not where a float32 holds the number exactly, as 0.5. By the compiler.
    FLOAT32_CONSTANT;

    // `x + (ifx c then 0.01 else -0.01)` with a float64 x -> `(ifx c then cast(float64) 0.01 else cast(float64) -0.01)`. Round 11, probe math_literals*: an `ifx` of 1.0 and -1.0 is a float32. That it then keeps a
    // float32's 0.01 is inferred, from a test of testkit's that is off by just that. A cast number is the nearest float64 (probe math_float32_constants). Not for numbers that a float32 holds. By the compiler.
    FLOAT_IFX;

    // Math's `pow`, `atan2`, `exp` and `sqrt` of float64s, and `sqrt` of float32s: reported, apart from the others. Round 11, probes math_*, with the numbers in entries 68 and 77. By the compiler.
    MATH_PROCEDURE;

    // `wav_bytes(pcm, 1, RATE)`, with `RATE :: 44100;` and a u32 parameter -> `cast(u32) RATE`, if somewhere `rate := RATE` or a parameter's default has its type from the constant. Round 10,
    // soloud/tests/render.jai:912: "Number signedness mismatch. Type wanted: u32; type given: s64." The result compiled there in round 11. Why that constant, is inferred: many others become what is wanted
    // there, as BLAKE3_OUT_LEN in blake3, MIDI_EVENT in lv2 and those of clap, font and opus, and RATE is the only one that such a declaration uses. By the compiler.
    INTEGER_CONSTANT;

    // `cast(string) .[c]`: reported. Round 12, git2/module.jai:4815: "Attempt to match a unary '.' literal, that is not a struct, to a struct type." By tokens.
    CAST_OF_LIST;

    // `check(t, () -> int, "...")`: reported. Round 12, sqlite/orm/json/tests/json.jai:1228: "In the Type slot of a declaration, we need a constant Type, but we got an expression of type 'string'". That the string is
    // read as a second result is inferred. By tokens.
    PROCEDURE_TYPE_ARGUMENT;

    // `live: union { a: int; } = .{a = 5};`: reported. Round 12, sqlite/orm/tests/extras.jai:746: "Struct literals cannot be used to provide values for untagged unions." By the compiler.
    UNION_LITERAL;

    // `max(1, margin * 2)` with a float64: reported. Round 12, ffmpeg/module.jai:815: "Procedure call did not match any of the possible overloads", "(s64/literal, float64)". By the compiler.
    MIXED_ARGUMENTS;

    // `using_node == node`, a *Code_Using and a *Code_Node: reported. Round 12, sqlite/orm/transaction_check.jai:471: "Type wanted: *Code_Using; type given: *Code_Node". By the compiler.
    OTHER_POINTER;

    // Modules, names, notes and operators that only Jacket has: reported. Entries 16, 20, 23, 24, 26, 27, 28 and 29.
    JACKET_ONLY;

    // A call of a standard-library procedure that only Jacket has -> a call of our own that does the same (Options.replacements).
    // By the compiler, which says whose procedure it is. Code it didn't check is reported.
    REPLACEMENT;
}

// Bare names whose `lib` form the official compiler loaded on Linux (probes link_*_libm, libname_*, and foreign_libc_run for libc).
// Jacket takes either on Linux and macOS. "iconv" and "objc" aren't here: nobody has run the official compiler on macOS, and
// `libiconv` failed on Linux, where glibc has none.
LIBRARY_NAMES :: string.["m", "pthread", "dl", "rt", "c", "c++"];

// Names only Jacket has, with what there is instead. Declared in the same file, a name is the program's own.
Missing_Name :: struct { name: string; instead: string; probed: bool; }
MISSING_NAMES :: Missing_Name.[
    .{"offset_of", "round 6, question layout_directives: type_info(T).members has each member's offset_in_bytes", true},
    .{"align_of", "round 6, question layout_directives: T's offset after a u8 in a struct is its alignment", true},
    .{"delete_directory_tree", "entry 26, probe name_delete_directory_tree: delete the files, then the empty folders", true},
    .{"BUILD_OS", "entry 24: OS is the host's inside #run", false},
    .{"BUILD_CPU", "entry 24: CPU is the host's inside #run", false},
    .{"LANGUAGE_VERSION_MAJOR", "entry 24", false},
    .{"LANGUAGE_VERSION_MINOR", "entry 24", false},
    .{"black_box", "entry 24: store the result in a global", false},
    .{"float16", "round 9, onnxruntime/module.jai:760", true},
    .{"s128", "entry 24", false},
    .{"float128", "entry 24", false},
    .{"atomic_load_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_store_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_exchange_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_add_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_sub_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_and_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_or_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_xor_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_compare_exchange_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"compiler_set_memory_breakpoint", "entry 29", false},
    .{"get_runtime_info", "entry 29", false},
    .{"developer_debug", "entry 29", false},
    .{"jaic_build_settings", "entry 29", false},
    .{"jaic_build_settings_applied", "entry 29", false},
];

// Notes that Jacket's compiler reads (its audit finds no other code that uses them). On another compiler they're plain notes, without the effect.
MISSING_NOTES :: string.["@Module_Asm", "@Interpolates", "@Section", "@Cold", "@Interrupt"];

// Which systems a piece of code can be compiled for.
OS_WINDOWS :: 1;
OS_LINUX   :: 2;
OS_MACOS   :: 4;
OS_OTHER   :: 8;   // Android, iOS, WASM and anything else
OS_ALL     :: 15;

#scope_module

Translator :: struct {
    syntax: *Syntax;
    result: *Translation;
    facts: *File_Facts;    // null when there are none for this file
    all_facts: *Facts;
    systems: int;
    replacements: [] Replacement;

    stack: [..] Frame;
    procedures: [] *Procedure;   // by the index of the `{` of the body
    braces: [] Brace;            // what each `{` opens, where that was found out before reaching it
    ifx_done: int;               // the end of the last ifx between literals
    declared_read: bool;
    declared: Table(string, bool);   // the names the file declares, and whether any is a constant. Read when first asked for
    skip_to: int;                // the layout checks before this token have been dealt with
    headers_done: int;           // what stands before this token in parameters or results has been told
    foreign_names: Table(string, bool);
    reaches: [..] Text_Reach;    // the casts whose reach this token is in, the innermost last
    needs_layout_helper: bool;
    layout_check, layout_of, layout_basic: string;   // the helper's names
    scope: string;               // the last scope directive outside procedures. "" for none
    guarded := -1;               // the first token of the last statement under an #if without braces
}

Brace :: enum u8 { UNKNOWN; PROCEDURE; STATIC_IF; JACKET_IF; STRUCT; PACKED_STRUCT; CODE; }

Frame :: struct {
    kind: enum u8 { FILE; BLOCK; LITERAL; PROCEDURE; STATIC_IF; STRUCT; CODE; };
    open: int;               // the token that opened it
    procedure: *Procedure;   // PROCEDURE: null for a #modify or a plain #run block
    in_macro: bool;
    jacket_only: bool;       // inside `#if #exists(BUILD_OS) {`
    packed: bool;            // STRUCT
    os: int;
    surely: int;             // STATIC_IF: the systems for which some condition of the chain so far is surely true
    statement_os: int;       // the systems of a running #if statement without braces, at this level
    statement_surely: int;
    in_statement_if: bool;
    unsure: bool;            // under a condition that may hold for fewer systems than its text says: it has more in it than OS and CPU
    statement_unsure: bool;
    chain_unsure: bool;      // STATIC_IF: is that so for a condition of its own chain, not only around it?
}

Procedure :: struct {
    parameters: int;           // the `(`
    returns_from: int;         // the return list, without any parentheses around all of it
    returns_to: int;
    return_count: int;
    return_names: [..] string; // "" for one without
    has_defaults: bool;
    is_macro: bool;
}

apply_rules :: (t: *Translator) {
    s := t.syntax;
    t.procedures = NewArray(s.tokens.count, *Procedure);
    t.braces = NewArray(s.tokens.count, Brace);
    array_add(*t.stack, .{kind = .FILE, open = -1, os = t.systems});
    defer {
        for t.procedures if it { array_free(it.return_names); free(it); }
        array_free(t.procedures);
        array_free(t.braces);
        array_free(t.stack);
        deinit(*t.declared);
        deinit(*t.foreign_names);
        array_free(t.reaches);
    }

    chain_depth := -1;   // the level at which an #if chain just ended, which an `else` may continue
    chain_surely := 0;
    chain_unsure := false;
    starts := true;      // does this token start a statement?

    i := 0;
    while i < s.tokens.count {
        if i < t.skip_to { i = t.skip_to; continue; }   // it ends after a `;`, so a statement starts there, as it did here
        token := *s.tokens[i];
        started := starts;
        starts = false;
        depth := t.stack.count - 1;
        rule_values(t, i);

        if token.kind == {
            case .NOTE;
                check_missing_note(t, i);
                rule_note_space(t, i);
                starts = started;
                i += 1;
                continue;
            case .NUMBER;
                rule_long_number(t, i);
                rule_smallest(t, i);
                i += 1;
                continue;
            case .STRING;
                i += 1;
                continue;
        }

        if started && !is(s, i, "else") && chain_depth == depth chain_depth = -1;

        if started && (is(s, i, "#assert") || is(s, i, "#if")) && rule_layout(t, i) { starts = true; continue; }

        // #if, and `else` after one.
        continues := started && is(s, i, "else") && chain_depth == depth;
        if started && (is(s, i, "#if") || continues) {
            excluded := ifx continues then chain_surely else 0;
            unsure := continues && chain_unsure;
            if continues { chain_depth = -1; i += 1; }
            maybe, surely := OS_ALL, OS_ALL;
            body := i;
            if is(s, i, "#if") {
                body = condition_end(s, i + 1);
                strange: bool;
                maybe, surely, strange = systems_of(s, i + 1, body);
                if strange unsure = true;
                check_static_switch(t, i, body);
                rule_exists_import(t, i, body);
                rule_static_type_info(t, i + 1, body);
            }
            os := current_os(t) & maybe & ~excluded;
            surely |= excluded;
            if is(s, body, "{") {
                t.braces[body] = ifx is(s, i, "#if") && holds_only_on_jacket(s, i + 1, body) then Brace.JACKET_IF else .STATIC_IF;
                push(t, body, os, surely);
                t.stack[t.stack.count - 1].unsure |= unsure;
                t.stack[t.stack.count - 1].chain_unsure = unsure;
                starts = true;
                i = body + 1;
                continue;
            }
            // Without braces, the next statement is what's under the condition.
            frame := *t.stack[depth];
            frame.in_statement_if = true;
            frame.statement_os = os;
            frame.statement_surely = surely;
            frame.statement_unsure = unsure;
            t.guarded = body;
            starts = true;
            i = body;
            continue;
        }

        if token.kind == .PUNCTUATION {
            if token.text == {
                case "{"; #through;
                case ".{";
                    if is(s, i, ".{") rule_array_literal(t, i);
                    push(t, i, current_os(t), 0);
                    starts = token.text == "{";
                case "}";
                    closed := pop(*t.stack);
                    was_literal := closed.kind == .LITERAL;
                    if closed.kind == .STATIC_IF { chain_depth = t.stack.count - 1; chain_surely = closed.surely; chain_unsure = closed.chain_unsure; }
                    if !was_literal {
                        // The end of a block also ends a statement under an #if without braces, as `#if X f :: () { }`.
                        frame := *t.stack[t.stack.count - 1];
                        if frame.in_statement_if && closed.kind != .STATIC_IF { end_statement_if(frame); chain_depth = t.stack.count - 1; chain_surely = frame.statement_surely; chain_unsure = frame.statement_unsure; }
                        starts = true;
                    }
                case ";";
                    frame := *t.stack[depth];
                    if frame.in_statement_if { end_statement_if(frame); chain_depth = depth; chain_surely = frame.statement_surely; chain_unsure = frame.statement_unsure; }
                    starts = true;
                case "-"; rule_integer_to_float(t, i);
                case "(";
                    if may_be_parameters(s, i) { rule_named_like_type(t, i); read_procedure(t, i); }
                case "!="; rule_nan(t, i);
                case ".["; rule_cast_list(t, i);
                case "->"; rule_type_argument(t, i);
                case "<<<="; #through;
                case ">>>=";
                    problem(t, .PROBABLY_MISSING, .JACKET_ONLY, i, tprint("the operator % is Jacket's (entry 24)", token.text));
            }
            i += 1;
            continue;
        }

        if token.kind == .DIRECTIVE {
            if token.text == {
                case "#assert";            rule_assert(t, i);
                case "#scope_file";        #through;
                case "#scope_module";      #through;
                case "#scope_export";      rule_scope(t, i); starts = true;   // it has no `;`
                case "#module_parameters"; rule_module_parameters(t, i);
                case "#system_library";    #through;
                case "#library";           rule_library_name(t, i);
                case "#import";            check_import(t, i);
                case "#load";              check_load(t, i);
                case "#jaic_type";         problem(t, .PROBABLY_MISSING, .JACKET_ONLY, i, "#jaic_type is Jacket's own (entry 24)");
                case "#ifx";               rule_static_ifx(t, i);
                case "#asm";               rule_asm(t, i);
                case "#code";
                    j := i + 1;
                    while is(s, j, ",") j += 2;
                    if is(s, j, "{") t.braces[j] = .CODE;
                case "#run";
                    j := i + 1;
                    while is(s, j, ",") j += 2;
                    // `#run { }` and `#run -> T { }` are procedures of their own.
                    if is(s, j, "{") t.braces[j] = .PROCEDURE;
                    if is(s, j, "->") read_returns(t, j, j);
            }
            i += 1;
            continue;
        }

        rule_integer_to_float(t, i);
        if started { rule_declaration(t, i); rule_constant(t, i); }
        rule_foreign_name(t, i);
        if token.text == {
            case "enum"; #through;
            case "enum_flags"; rule_enum(t, i);
            case "`return";  rule_backtick(t, i); rule_return(t, i);
            case "return";   rule_return(t, i);
            case "ifx";      rule_ifx(t, i);
            case "cast";     rule_type_cast(t, i);
            case "NewArray"; rule_new(t, i, 2);
            case "New";      rule_new(t, i, 1);
            case "struct";   #through;
            case "union";    mark_struct(t, i);
            case "type_of";  rule_circular(t, i);
            case "for_expansion"; rule_for_expansion(t, i);
            case;            rule_format(t, i); if !rule_replacement(t, i) check_missing_name(t, i);
        }
        i += 1;
    }
    if t.needs_layout_helper add_layout_helper(t);
    if has_code(t) t.result.asks_compiler = true;
}

end_statement_if :: (frame: *Frame) { frame.in_statement_if = false; }

current_os :: (t: *Translator) -> int {
    frame := *t.stack[t.stack.count - 1];
    return ifx frame.in_statement_if then frame.os & frame.statement_os else frame.os;
}

is_unsure :: (t: *Translator) -> bool {
    frame := *t.stack[t.stack.count - 1];
    return frame.unsure || frame.in_statement_if && frame.statement_unsure;
}

// Did the compiler check this code for every system it can be compiled for? If one wasn't asked about, or its compile failed, the types there may be others.
facts_are_complete :: (t: *Translator) -> bool {
    if !t.facts return false;
    return (current_os(t) & (OS_WINDOWS | OS_LINUX | OS_MACOS) & ~t.facts.known) == 0;
}

push :: (t: *Translator, open: int, os: int, surely: int) {
    parent := *t.stack[t.stack.count - 1];
    frame := Frame.{kind = .BLOCK, open = open, os = os, in_macro = parent.in_macro, jacket_only = parent.jacket_only, surely = surely, unsure = is_unsure(t)};
    if is(t.syntax, open, ".{") frame.kind = .LITERAL;
    else if t.braces[open] == {
        case .STATIC_IF; frame.kind = .STATIC_IF;
        case .JACKET_IF; frame.kind = .STATIC_IF; frame.jacket_only = true;
        case .CODE;      frame.kind = .CODE;
        case .STRUCT;    frame.kind = .STRUCT;
        case .PACKED_STRUCT; frame.kind = .STRUCT; frame.packed = true;
        case .PROCEDURE;
            frame.kind = .PROCEDURE;
            frame.procedure = t.procedures[open];
            if frame.procedure && frame.procedure.is_macro frame.in_macro = true;
    }
    array_add(*t.stack, frame);
}

edit :: (t: *Translator, rule: Rule, start: int, end: int, text: string) {
    array_add(*t.result.edits, .{start, end, text, rule});
}

changed :: (t: *Translator, rule: Rule, i: int, message: string) {
    array_add(*t.result.changes, .{rule, t.syntax.tokens[i].line, copy_string(message)});
}

problem :: (t: *Translator, kind: Problem_Kind, rule: Rule, i: int, message: string) {
    if rule == .JACKET_ONLY && t.stack[t.stack.count - 1].jacket_only return;
    array_add(*t.result.problems, .{kind, rule, t.syntax.tokens[i].line, copy_string(message)});
}

// ---------------------------------------------------------------------------------------------------------------------
// ASSERT_MESSAGE

rule_assert :: (t: *Translator, at: int) {
    s := t.syntax;
    if !is(s, at + 1, "(") return;
    close := s.match[at + 1];
    comma := find_outside_brackets(s, at + 2, close, ",");
    if comma == close return;   // no message, or one after the parentheses: both compilers take it

    // Only a literal: without the comma, anything else could read on from the condition, as `x (y)` does.
    if comma + 2 != close || kind_of(s, comma + 1) != .STRING || comma == at + 2 {
        problem(t, .REJECTED, .ASSERT_MESSAGE, at, "#assert with parentheses around a message that isn't one string literal: write  #assert condition \"message\";");
        return;
    }
    open := s.tokens[at + 1];
    separated := open.start > s.tokens[at].end || s.text[open.end] <= 32;
    edit(t, .ASSERT_MESSAGE, open.start, open.end, ifx separated then "" else " ");
    // Keep what separated the two. `#assert(x,"m")` has nothing there but the comma.
    gap := s.tokens[comma + 1].start - s.tokens[comma].end;
    edit(t, .ASSERT_MESSAGE, s.tokens[comma].start, s.tokens[comma].end, ifx gap == 0 then " " else "");
    edit(t, .ASSERT_MESSAGE, s.tokens[close].start, s.tokens[close].end, "");
    changed(t, .ASSERT_MESSAGE, at, "#assert(condition, \"message\") -> #assert condition \"message\"");
}

// ---------------------------------------------------------------------------------------------------------------------
// LAYOUT_CHECK

Layout_Assert :: struct {
    kind: enum u8 { SIZE; ALIGNMENT; OFFSET; };
    condition: string;   // of an #if without braces before it, as written. "" for none
    type: string;        // as written
    member: string;      // with its quotes
    number: string;
    first, last: int;    // tokens. `last` is the `;`
}

// `#assert(size_of(T) == 8);`, with or without the parentheses, and perhaps `#if CONDITION` before it. Nothing more: with a message, say, it isn't one.
read_layout_assert :: (s: *Syntax, at: int) -> Layout_Assert, ok: bool {
    a: Layout_Assert;
    a.first = at;
    i := at;
    if is(s, i, "#if") {
        body := condition_end(s, i + 1);
        if !is(s, body, "#assert") return a, false;
        a.condition = text_of(s, i + 1, body);
        i = body;
    }
    if !is(s, i, "#assert") return a, false;
    i += 1;
    outer := -1;
    if is(s, i, "(") { outer = s.match[i]; i += 1; }
    if      is(s, i, "size_of")   a.kind = .SIZE;
    else if is(s, i, "align_of")  a.kind = .ALIGNMENT;
    else if is(s, i, "offset_of") a.kind = .OFFSET;
    else return a, false;
    if !is(s, i + 1, "(") return a, false;
    close := s.match[i + 1];
    comma := find_outside_brackets(s, i + 2, close, ",");
    a.type = text_of(s, i + 2, comma);
    if a.kind == .OFFSET {
        if comma + 2 != close || kind_of(s, comma + 1) != .STRING || s.tokens[comma + 1].text[0] != #char "\"" return a, false;
        a.member = s.tokens[comma + 1].text;
    } else if comma != close return a, false;
    // The helper is for structs and unions, and finds their own members. One that comes through `using` isn't among them. So the type has to stand in this file, to see that.
    if a.kind != .SIZE {
        open := struct_body(s, i + 2, comma);
        member := ifx a.member then slice(a.member, 1, a.member.count - 2) else "";
        if open < 0 { if !is_math_vector(s, a.type, member) return a, false; }
        else if member && !has_own_member(s, open, member) return a, false;
    }
    if !a.type || !is(s, close + 1, "==") || kind_of(s, close + 2) != .NUMBER return a, false;
    a.number = s.tokens[close + 2].text;
    a.last = close + 3;
    if outer >= 0 { if a.last != outer return a, false; a.last += 1; }
    return a, is(s, a.last, ";");
}

// The `{` of the struct or union that the tokens name, as `T` or `T.inner`, if it stands in this file. -1 if not, or for another type.
struct_body :: (s: *Syntax, from: int, to: int) -> int {
    open := -1;
    body_from, body_to := 0, s.tokens.count;
    i := from;
    while i < to {
        if kind_of(s, i) != .WORD return -1;
        open = struct_named(s, s.tokens[i].text, body_from, body_to);
        if open < 0 return -1;
        body_from, body_to = open + 1, s.match[open];
        i += 1;
        if i < to && !is(s, i, ".") return -1;
        i += 1;
    }
    return open;
}

// The library's Math module has these, and a binding can use one under another name, as box2d's `Vec2 :: Vector2;`. They have their members themselves.
is_math_vector :: (s: *Syntax, type: string, member: string) -> bool {
    name := type;
    for s.tokens if it.kind == .WORD && it.text == type && is(s, it_index + 1, "::") && kind_of(s, it_index + 2) == .WORD {
        last := it_index + 2;
        while is(s, last + 1, ".") && kind_of(s, last + 2) == .WORD last += 2;   // Math.Vector2
        if is(s, last + 1, ";") name = s.tokens[last].text;
        break;
    }
    members := "";
    if name == "Vector2" members = "xy";
    else if name == "Vector3" members = "xyz";
    else if name == "Vector4" || name == "Quaternion" members = "xyzw";
    else return false;
    if member.count > 1 return false;
    if member for members if it == member[0] return true;
    return member.count == 0;
}

// Does the member stand directly in the struct whose `{` is given?
has_own_member :: (s: *Syntax, open: int, member: string) -> bool {
    body_to := s.match[open];
    i := open + 1;
    while i < body_to {
        // The braces of an #if hold members of the struct around them.
        if is(s, i, "#if") {
            while i < body_to && !is(s, i, "{") && !is(s, i, ";") i += 1;
            i += 1;
            continue;
        }
        if kind_of(s, i) == .WORD && s.tokens[i].text == member && (is(s, i - 1, "{") || is(s, i - 1, ";") || is(s, i - 1, "}") || is(s, i - 1, "using") || is(s, i - 1, ",") || is(s, i - 1, "#as") || kind_of(s, i - 1) == .NOTE)
            && (is(s, i + 1, ":") || is(s, i + 1, ":=") || is(s, i + 1, ",")) return true;
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    return false;
}

// The `{` of `NAME :: struct {`, `NAME: union {` or the like, between two tokens. -1 without one.
struct_named :: (s: *Syntax, name: string, from: int, to: int) -> int {
    for i: from..to-1 {
        if kind_of(s, i) != .WORD || s.tokens[i].text != name || !(is(s, i + 1, "::") || is(s, i + 1, ":")) continue;
        if !is(s, i + 2, "struct") && !is(s, i + 2, "union") continue;
        j := i + 3;
        while j < to && !is(s, j, "{") && !is(s, j, ";") j = ifx opens_here(s, j) then s.match[j] + 1 else j + 1;
        if is(s, j, "{") return j;
    }
    return -1;
}

text_of :: (s: *Syntax, from: int, to: int) -> string {
    if to <= from return "";
    return slice(s.text, s.tokens[from].start, s.tokens[to - 1].end - s.tokens[from].start);
}

// If a layout check stands at `at`: translates it and all that follow it directly, and says true.
rule_layout :: (t: *Translator, at: int) -> bool {
    s := t.syntax;
    checks: [..] Layout_Assert;
    checks.allocator = temp;
    i := at;
    only_sizes := true;
    while i < s.tokens.count {
        a, ok := read_layout_assert(s, i);
        if !ok break;
        // Only blanks between them: a comment there would be lost.
        if checks && !is_blank(slice(s.text, s.tokens[i - 1].end, s.tokens[i].start - s.tokens[i - 1].end)) break;
        if contains(text_of(s, a.first, a.last + 1), "//") || contains(text_of(s, a.first, a.last + 1), "/*") break;
        if a.kind != .SIZE only_sizes = false;
        array_add(*checks, a);
        i = a.last + 1;
    }
    if only_sizes return false;   // `size_of` is fine on both
    // A statement under an #if without braces, or before an `else`, is one statement, and would become several.
    if t.stack[t.stack.count - 1].in_statement_if || is(s, i, "else") return false;

    if !t.needs_layout_helper {
        t.needs_layout_helper = true;
        t.layout_check, t.layout_of, t.layout_basic = layout_names(s);
    }
    newline := ifx uses_crlf(s.text, s.tokens[at].start) then "\r\n" else "\n";
    indent := line_indent(s.text, s.tokens[at].start);
    b: String_Builder;
    structs := 0;
    from := 0;
    while from < checks.count {
        first := checks[from];
        size, alignment := "-1";
        names, offsets: String_Builder;
        members := 0;
        to := from;
        while to < checks.count {
            c := checks[to];
            if c.type != first.type || c.condition != first.condition break;
            if c.kind == .SIZE      { if size != "-1" break; size = c.number; }
            if c.kind == .ALIGNMENT { if alignment != "-1" break; alignment = c.number; }
            if c.kind == .OFFSET {
                separator := ifx members then ", " else "";
                print_to_builder(*names, "%1%2", separator, c.member);
                print_to_builder(*offsets, "%1%2", separator, c.number);
                members += 1;
            }
            to += 1;
        }
        if from print_to_builder(*b, "%1%2", newline, indent);
        if alignment == "-1" && !members append(*b, text_of(s, first.first, first.last + 1));
        else {
            if first.condition print_to_builder(*b, "#if % { ", first.condition);
            print_to_builder(*b, "#run %(type_info(%(%)), %, %, string.[%], int.[%]);", t.layout_check, t.layout_of, first.type, size, alignment,
                builder_to_string(*names), builder_to_string(*offsets));
            if first.condition append(*b, " }");
            structs += 1;
        }
        from = to;
    }
    edit(t, .LAYOUT_CHECK, s.tokens[at].start, s.tokens[i - 1].end, builder_to_string(*b));
    for 1..structs changed(t, .LAYOUT_CHECK, at, "offset_of and align_of in a struct's layout checks -> one check that asks type_info");
    t.skip_to = i;
    return true;
}

is_blank :: (text: string) -> bool {
    for text if it > 32 return false;
    return true;
}

// The names of the helper, which are in file scope but mustn't be ones the file has already. If it has this very helper, it's used again.
layout_names :: (s: *Syntax) -> check: string, of: string, basic: string {
    check, of, basic := "check_layout", "Layout_Of", "Layout_Basic";
    attempt := 1;
    while true {
        if contains(s.text, tprint(LAYOUT_MARK, check)) return check, of, basic;
        used := false;
        for s.tokens if it.kind == .WORD && (it.text == check || it.text == of || it.text == basic) { used = true; break; }
        if !used return check, of, basic;
        attempt += 1;
        check, of, basic = sprint("check_layout_%", attempt), sprint("Layout_Of_%", attempt), sprint("Layout_Basic_%", attempt);
    }
    return check, of, basic;
}

add_layout_helper :: (t: *Translator) {
    s := t.syntax;
    if contains(s.text, tprint(LAYOUT_MARK, t.layout_check)) return;
    b: String_Builder;
    if s.text && s.text[s.text.count - 1] != #char "\n" append(*b, "\n");
    if t.scope != "#scope_file" append(*b, "#scope_file\n");
    append(*b, "\n");
    append(*b, replace(replace(replace(LAYOUT_HELPER, "check_layout", t.layout_check), "Layout_Of", t.layout_of), "Layout_Basic", t.layout_basic));
    text := builder_to_string(*b);
    if contains(s.text, "\r\n") text = replace(text, "\n", "\r\n");
    edit(t, .LAYOUT_CHECK, s.text.count, s.text.count, text);
}

LAYOUT_MARK :: "% :: (after_a_byte: *Type_Info_Struct";

#scope_export
LAYOUT_HELPER :: #string END
// Checks a struct's layout as this file compiles, against what the C compiler says: its size, its alignment, and where each member starts (-1: not
// checked). A name that isn't a member, or is there twice, fails as a wrong number does. In place of offset_of and align_of, which the official
// compiler doesn't have: it's given the struct after a single byte, which puts it at its alignment.
check_layout :: (after_a_byte: *Type_Info_Struct, size: int, alignment: int, names: [] string, offsets: [] int) {
    value := after_a_byte.members[1];
    Layout_Basic.assert(value.type.type == .STRUCT, "check_layout is for structs and unions");
    info := cast(*Type_Info_Struct) value.type;
    if size >= 0      Layout_Basic.assert(info.runtime_size == size, "% is % bytes, and % in C", info.name, info.runtime_size, size);
    if alignment >= 0 Layout_Basic.assert(value.offset_in_bytes == alignment, "% is aligned to % bytes, and to % in C", info.name, value.offset_in_bytes, alignment);
    Layout_Basic.assert(names.count == offsets.count, "%: % members and % offsets", info.name, names.count, offsets.count);
    for name, index: names {
        found := 0;
        for member: info.members {
            if member.name != name continue;
            found += 1;
            Layout_Basic.assert(member.offset_in_bytes == offsets[index], "%.% is at byte %, and at % in C", info.name, name, member.offset_in_bytes, offsets[index]);
        }
        Layout_Basic.assert(found == 1, "% has % members named %, not one", info.name, found, name);
    }
}
Layout_Of :: struct (T: Type) { byte: u8; value: T; }
Layout_Basic :: #import "Basic";
END
#scope_module

// ---------------------------------------------------------------------------------------------------------------------
// RETURN_FORWARD

rule_return :: (t: *Translator, at: int) {
    s := t.syntax;
    // `return,invoker x;` is the newer spelling.
    to_invoker := s.tokens[at].text[0] == #char "`";
    start := at + 1;
    if is(s, at + 1, ",") && is(s, at + 2, "invoker") { to_invoker = true; start = at + 3; }
    end := statement_end(s, start);
    if end == start || !is(s, end, ";") return;
    if count_commas(s, start, end) > 0 return;

    frame := nearest_procedure(t);
    p := frame.procedure;
    call := is_plain_call(s, start, end);

    // How many values the expression gives. 0: not known.
    values := 0;
    if facts_are_complete(t) values = returned_values(t.facts, s.tokens[at]);
    if values == 1 return;

    if to_invoker {
        // It returns from whatever procedure the macro is used in, which may want one value or several.
        if values > 1 || call problem(t, ifx values then Problem_Kind.REJECTED else .UNDECIDED, .RETURN_FORWARD, at, "returns to the macro's caller with a call that gives, or may give, several values: destructure it in the macro");
        return;
    }
    if !p || p.return_count < 2 return;
    if !call && values < 2 {
        // `return x;` is one value, and the others have defaults. Without defaults it has to give them all.
        if !p.has_defaults problem(t, .REJECTED, .RETURN_FORWARD, at, "forwards several values from something that isn't a plain call: destructure it, then return them");
        return;
    }
    if in_code(t) && values != p.return_count {
        problem(t, .UNDECIDED, .RETURN_FORWARD, at, "in #code, which may be inserted in another procedure, and the call isn't known to give as many values as the one around it returns");
        return;
    }
    if !values {
        if p.has_defaults {
            problem(t, .UNDECIDED, .RETURN_FORWARD, at, "may forward several values: the procedure's defaults allow either, and the compiler didn't say what the call returns");
            return;
        }
        values = p.return_count;
    }
    count := min(values, p.return_count);

    names: [..] string;
    names.allocator = temp;
    outermost := frame;
    for t.stack if it.kind == .PROCEDURE && it.procedure { outermost = *it; break; }
    first, last := outermost.procedure.parameters, s.match[outermost.open];
    // `first` is the `->` of a `#run`, whose code the compiler shows only for the system it runs on.
    hidden_readers := is(s, first, "->") || !facts_are_complete(t) || !was_checked(t.facts, s.tokens[at]) || may_read_names_later(t, first, last);
    for 0..count-1 {
        name := p.return_names[it];
        if !name name = name_for(s, p, it);
        if !hidden_readers { array_add(*names, fresh_name(s, name, first, last, p, names)); continue; }
        name = tprint("forwarded_%", name);
        for names if it == name name = tprint("%_%", name, it_index + 2);
        if contains(s.text, name) {
            problem(t, .UNDECIDED, .RETURN_FORWARD, at, tprint("forwards several values, and the new variables for them might be read by a defer, a macro or inserted text: % is in the file already", name));
            return;
        }
        array_add(*names, name);
    }
    list := join(..names, ", ",, temp);

    ret := s.tokens[at];
    semicolon := s.tokens[end];
    indent, first_on_line := line_indent(s.text, ret.start);
    if needs_braces(t, at) {
        // The braces of an #if aren't a block: what they hold belongs to the scope around it. So after one, two pairs.
        twice := t.guarded == at;
        edit(t, .RETURN_FORWARD, ret.start, ret.end, sprint("%1{ %2 :=", ifx twice then "{ " else "", list));
        edit(t, .RETURN_FORWARD, semicolon.end, semicolon.end, sprint(" return %1; }%2", list, ifx twice then " }" else ""));
    } else {
        edit(t, .RETURN_FORWARD, ret.start, ret.end, sprint("% :=", list));
        separator := " ";
        if first_on_line separator = tprint("%1%2", ifx uses_crlf(s.text, ret.start) then "\r\n" else "\n", indent);
        edit(t, .RETURN_FORWARD, semicolon.end, semicolon.end, sprint("%return %;", separator, list));
    }
    changed(t, .RETURN_FORWARD, at, tprint("return of a call that gives % values -> destructured first", values));
}

// Could something in the procedure read a variable by its name after this `return`, or otherwise than by a word we see? A `defer`, also one that a macro leaves; inserted
// text; the expansion of a loop; any sign, if the program has an operator that's a macro. Only for code the compiler checked: elsewhere any call may be a macro's.
may_read_names_later :: (t: *Translator, from: int, to: int) -> bool {
    s := t.syntax;
    for i: from..to {
        if is(s, i, "defer") || is(s, i, "`defer") || is(s, i, "#insert") return true;
        if is(s, i, "for") && table_find_pointer(*t.all_facts.macros, "for_expansion") return true;
        if kind_of(s, i) == .WORD && (table_find_pointer(*t.all_facts.macros, s.tokens[i].text) || calls_macro(t.facts, s.tokens[i])) return true;
    }
    return t.all_facts.operator_macros;
}

// For a value the procedure doesn't name: `result` for the first, and for another what its type says it is.
name_for :: (s: *Syntax, p: *Procedure, index: int) -> string {
    if index == 0 return "result";
    at := p.returns_from;
    for 1..index at = find_outside_brackets(s, at, p.returns_to, ",") + 1;
    end := find_outside_brackets(s, at, p.returns_to, ",");
    type := s.tokens[end - 1].text;
    if type == "bool" return "ok";
    if ends_with(type, "Error") return "error";
    return tprint("result_%", index + 1);
}

nearest_procedure :: (t: *Translator) -> *Frame {
    for < t.stack if it.kind == .PROCEDURE || it.kind == .FILE return *t.stack[it_index];
    return *t.stack[0];
}

in_code :: (t: *Translator) -> bool {
    for < t.stack {
        if it.kind == .CODE return true;
        if it.kind == .PROCEDURE return false;
    }
    return false;
}

// Declaring the names needs a block of its own unless the `return` stands directly in one. A block under #if doesn't count: its names
// go in the scope around it, where the next translated `return` may declare the same ones.
needs_braces :: (t: *Translator, at: int) -> bool {
    s := t.syntax;
    frame := *t.stack[t.stack.count - 1];
    if frame.kind == .STATIC_IF || frame.in_statement_if return true;
    if is(s, at - 1, "{") || is(s, at - 1, ";") return false;
    if is(s, at - 1, "}") return is(s, s.match[at - 1], ".{");   // `if x == .{1} return f();`
    return true;
}

// `name`, or one made from it, that nothing in the procedure mentions: the call may use a variable of that name.
fresh_name :: (s: *Syntax, name: string, from: int, to: int, p: *Procedure, taken: [] string) -> string {
    candidate := name;
    attempt := 0;
    while true {
        used := false;
        for taken if it == candidate { used = true; break; }
        for i: from..to {
            if used break;
            if i >= p.returns_from && i < p.returns_to continue;   // where the procedure names what it returns
            token := *s.tokens[i];
            if token.kind != .WORD || is(s, i - 1, ".") continue;
            text := token.text;
            if text[0] == #char "`" text = slice(text, 1, text.count - 1);
            if text == candidate used = true;
        }
        if !used return candidate;
        attempt += 1;
        candidate = ifx attempt == 1 then tprint("the_%", name) else tprint("the_%_%", name, attempt);
    }
    return candidate;
}

// `a.b(c)`, `f(x)[1].g()`: names, members, indexes and calls only, ending in a call.
is_plain_call :: (s: *Syntax, from: int, to: int) -> bool {
    i := from;
    if is(s, i, "inline") || is(s, i, "no_inline") i += 1;
    if is(s, i, "(") {
        if s.match[i] == to - 1 return is_plain_call(s, i + 1, to - 1);
        i = s.match[i] + 1;
    } else if kind_of(s, i) == .WORD {
        word := s.tokens[i].text;
        if word == "ifx" || word == "cast" || word == "xx" || word == "if" || word == "case" return false;
        i += 1;
    } else return false;
    ended_in_call := false;
    while i < to {
        ended_in_call = false;
        if is(s, i, "(") { ended_in_call = true; i = s.match[i] + 1; }
        else if is(s, i, "[") i = s.match[i] + 1;
        else if is(s, i, ".{") || is(s, i, ".[") i = s.match[i] + 1;
        else if is(s, i, ".*") i += 1;
        else if is(s, i, ".") && kind_of(s, i + 1) == .WORD i += 2;
        else return false;
    }
    return ended_in_call;
}

statement_end :: (s: *Syntax, from: int) -> int { return find_outside_brackets(s, from, s.tokens.count, ";"); }

uses_crlf :: (text: string, at: int) -> bool {
    i := at;
    while i < text.count && text[i] != #char "\n" i += 1;
    return i > 0 && i < text.count && text[i - 1] == #char "\r";
}

// ---------------------------------------------------------------------------------------------------------------------
// BACKTICKED_RETURN

rule_backtick :: (t: *Translator, at: int) {
    token := t.syntax.tokens[at];
    edit(t, .BACKTICKED_RETURN, token.start, token.end, "return,invoker");
    changed(t, .BACKTICKED_RETURN, at, "`return -> return,invoker");
}

// ---------------------------------------------------------------------------------------------------------------------
// IFX_LITERALS

rule_ifx :: (t: *Translator, at: int) {
    s := t.syntax;
    if at < t.ifx_done return;   // one inside another goes with that one
    arms := read_ifx(s, at);
    likely := min(how_constant(s, arms.first, arms.first_end), ifx arms.second then how_constant(s, arms.second, arms.end) else .SURE);
    if likely == .NO return;

    from, to := at, arms.end;
    while is(s, from - 1, "(") && s.match[from - 1] == to && !is_call_bracket(s, from - 1) { from -= 1; to += 1; }
    if is(s, from - 1, ")") && is_cast(s, s.match[from - 1]) return;       // `cast(u32) ifx ...` has its type
    if is(s, from - 1, "xx") return;                                       // so does this, from its place
    if (is(s, from - 1, ":=") || is(s, from - 1, "::")) && is(s, to, ";") return;   // an s64 on both
    if is(s, from - 1, "<<") || is(s, from - 1, ">>") || is(s, from - 1, "<<=") || is(s, from - 1, ">>=") return;   // how far: any integer does

    known, type := false, "";
    if t.facts known, type = ifx_type(t.all_facts, t.facts, s.tokens[at]);
    if known && !type return;   // not constants
    if known && !facts_are_complete(t) { known = false; likely = .SURE; }
    if !known {
        if likely != .SURE {
            // Nothing in the text says it's a constant. Asking means compiling, so not for what is only a variable here.
            if !has_variable(t, arms.first, arms.end) t.result.asks_compiler = true;
            return;
        }
        t.ifx_done = arms.end;
        problem(t, .UNDECIDED, .IFX_LITERALS, at, "an ifx between integer constants is an s64 on the official compiler, and gets its type from its place on Jacket: in code the compiler didn't check, or not for every system");
        return;
    }
    t.ifx_done = arms.end;
    if type == "s64" || type == "other" return;
    if type == "differs" {
        problem(t, .UNDECIDED, .IFX_LITERALS, at, "an ifx between integer constants is an s64 on the official compiler, and gets its type from its place on Jacket: in a polymorphic procedure, or with a type that differs");
        return;
    }
    if type == "distinct" || begins_with(type, "float") {
        problem(t, .UNPROBED, .IFX_LITERALS, at, tprint("an ifx between integer constants is an s64 on the official compiler, which may not become the % type that is wanted here", ifx type == "distinct" then "distinct" else type));
        return;
    }
    if is_without_then(s, at) {
        problem(t, .UNDECIDED, .IFX_LITERALS, at, tprint("an ifx between integer constants is an s64 on the official compiler, and % here on Jacket: this one has no `then`, and casts are only put in one that has", type));
        return;
    }
    cast_values(t, arms, type);
    changed(t, .IFX_LITERALS, at, tprint("an ifx between integer constants -> its values cast to %", type));
}

// Is one of these names, not in capitals, declared in the file as a variable, a parameter or a member, and never as a constant?
has_variable :: (t: *Translator, from: int, to: int) -> bool {
    s := t.syntax;
    if !t.declared_read {
        t.declared_read = true;
        for s.tokens {
            if it.kind != .WORD continue;
            constant := is(s, it_index + 1, "::");
            if !constant && !is(s, it_index + 1, ":") && !is(s, it_index + 1, ":=") continue;
            found, before := table_find(*t.declared, it.text);
            table_set(*t.declared, it.text, constant || (found && before));
        }
    }
    for i: from..to-1 {
        if kind_of(s, i) != .WORD || is(s, i - 1, ".") continue;
        word := s.tokens[i].text;
        if word == "it" || word == "it_index" return true;
        found, constant := table_find(*t.declared, word);
        if found && !constant && !in_capitals(word) return true;
    }
    return false;
}

cast_values :: (t: *Translator, arms: Ifx_Arms, type: string) {
    s := t.syntax;
    if is(s, arms.first, "ifx") cast_values(t, read_ifx(s, arms.first), type);
    else cast_value(t, arms.first, arms.first_end, type);
    if !arms.second return;
    if is(s, arms.second, "ifx") cast_values(t, read_ifx(s, arms.second), type);
    else if !is_plain_number(s, arms.second, arms.end) cast_value(t, arms.second, arms.end, type);
}

cast_value :: (t: *Translator, from: int, to: int, type: string) {
    s := t.syntax;
    // `cast(u8) 1 << 9` would be `(cast(u8) 1) << 9`.
    whole := is_plain_number(s, from, to) || is(s, from, "(") && s.match[from] == to - 1;
    if !whole {
        whole = true;
        for from..to-1 if kind_of(s, it) != .WORD && !is(s, it, ".") whole = false;   // E.X
    }
    edit(t, .IFX_LITERALS, s.tokens[from].start, s.tokens[from].start, sprint("cast(%) %", type, ifx whole then "" else "("));
    if !whole edit(t, .IFX_LITERALS, s.tokens[to - 1].end, s.tokens[to - 1].end, ")");
}

// Tokens. `second` is 0 without an `else`.
Ifx_Arms :: struct { first, first_end, second, end: int; without_then: bool; }

read_ifx :: (s: *Syntax, at: int) -> Ifx_Arms {
    arms: Ifx_Arms;
    i := at + 1;
    value := 0;   // where the value starts in `ifx c 5 else 6`: two operands in a row
    while i < s.tokens.count && !is(s, i, "then") {
        if closes_here(s, i) || is(s, i, ";") || is(s, i, ",") || is(s, i, "else") { arms.without_then = true; break; }
        if !value && i > at + 1 && ends_operand(s, i - 1) && (kind_of(s, i) == .WORD || kind_of(s, i) == .NUMBER || is(s, i, "#char")) value = i;
        if value && is(s, i, "ifx") { arms.without_then = true; break; }   // its `then` is its own
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    arms.first = i + 1;
    if arms.without_then arms.first = ifx value then value else at + 1;   // `ifx a else b` has the condition's own value
    arms.first_end = arm_end(s, arms.first);
    arms.end = arms.first_end;
    if is(s, arms.first_end, "else") {
        arms.second = arms.first_end + 1;
        arms.end = arm_end(s, arms.second);
    }
    return arms;
}

// This one or one that is a value of it.
is_without_then :: (s: *Syntax, at: int) -> bool {
    arms := read_ifx(s, at);
    return arms.without_then || is(s, arms.first, "ifx") && is_without_then(s, arms.first) || arms.second && is(s, arms.second, "ifx") && is_without_then(s, arms.second);
}

arm_end :: (s: *Syntax, from: int) -> int {
    if is(s, from, "ifx") return read_ifx(s, from).end;
    i := from;
    while i < s.tokens.count {
        if closes_here(s, i) || is(s, i, "{") || is(s, i, ";") || is(s, i, ",") || is(s, i, ",,") || is(s, i, "..") || is(s, i, "else") || is(s, i, "then") break;
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    return i;
}

// `3`, `-3` or `#char "a"`.
is_plain_number :: (s: *Syntax, from: int, to: int) -> bool {
    at := ifx is(s, from, "-") then from + 1 else from;
    if is(s, at, "#char") return to == at + 2;
    return to == at + 1 && kind_of(s, at) == .NUMBER;
}

// By the text alone, can these tokens be an integer constant?
How_Constant :: enum u8 { NO; POSSIBLE; SURE; }

how_constant :: (s: *Syntax, from: int, to: int) -> How_Constant {
    if to <= from return .NO;
    if is(s, from, "ifx") {
        arms := read_ifx(s, from);
        return min(how_constant(s, arms.first, arms.first_end), ifx arms.second then how_constant(s, arms.second, arms.end) else .SURE);
    }
    if is(s, from, ".") return .NO;   // an enum's value
    result := How_Constant.SURE;
    i := from;
    while i < to {
        token := *s.tokens[i];
        if token.kind == {
            case .NUMBER;
                if !is_integer(token.text) return .NO;
            case .STRING;
                return .NO;
            case .DIRECTIVE;
                if token.text != "#char" return .NO;
                i += 1;
            case .WORD;
                if token.text == "size_of" && is(s, i + 1, "(") { i = s.match[i + 1] + 1; continue; }
                if token.text == "true" || token.text == "false" || token.text == "null" || token.text == "cast" || token.text == "xx" || token.text == "inline" return .NO;
                last := i;
                while is(s, last + 1, ".") && kind_of(s, last + 2) == .WORD last += 2;
                i = last;
                if is(s, i + 1, "(") || is(s, i + 1, "[") || is(s, i + 1, ".{") || is(s, i + 1, ".[") return .NO;
                if !in_capitals(s.tokens[last].text) result = .POSSIBLE;
            case .PUNCTUATION;
                found := false;
                for string.["+", "-", "*", "/", "%", "|", "&", "^", "~", "<<", ">>", "(", ")"] if it == token.text found = true;
                if !found return .NO;
        }
        i += 1;
    }
    return result;
}

is_integer :: (text: string) -> bool {
    if begins_with(text, "0x") || begins_with(text, "0b") return true;
    for text if it == #char "." || it == #char "e" || it == #char "E" || it == #char "h" return false;
    return true;
}

in_capitals :: (name: string) -> bool {
    for name if it >= #char "a" && it <= #char "z" return false;
    return true;
}

// Does the `(` at `i` belong to a call or a cast, rather than stand around an expression?
is_call_bracket :: (s: *Syntax, i: int) -> bool {
    if is_cast(s, i) return true;
    if kind_of(s, i - 1) == .WORD {
        word := s.tokens[i - 1].text;
        return !(word == "return" || word == "then" || word == "else" || word == "ifx" || word == "if" || word == "xx" || word == "while" || word == "case");
    }
    return is(s, i - 1, "]") || is(s, i - 1, ".*");
}

// Is the `(` at `i` the one of `cast(T)` or `cast,trunc(T)`?
is_cast :: (s: *Syntax, i: int) -> bool {
    j := i - 1;
    while !is(s, j, "cast") {
        if !is(s, j - 1, ",") return false;   // a flag before this one, as in `cast,no_check,trunc(T)`
        j -= 2;
    }
    return true;
}

// ---------------------------------------------------------------------------------------------------------------------
// NAN_COMPARISON

rule_nan :: (t: *Translator, at: int) {
    s := t.syntax;
    from, left_calls  := operand_start(s, at);
    to,   right_calls := operand_end(s, at);
    if from == at || to == at + 1 return;
    // Without brackets around the whole of one: `(x + 1) != x + 1`.
    a0, a1, b0, b1 := from, at, at + 1, to;
    while is(s, a0, "(") && s.match[a0] == a1 - 1 { a0 += 1; a1 -= 1; }
    while is(s, b0, "(") && s.match[b0] == b1 - 1 { b0 += 1; b1 -= 1; }
    if a0 == a1 || a1 - a0 != b1 - b0 return;
    for 0..a1-a0-1 {
        a, b := *s.tokens[a0 + it], *s.tokens[b0 + it];
        if a.kind != b.kind || a.text != b.text return;
    }
    // A pointer or a literal isn't a NaN.
    if is(s, a0, "*") || a1 - a0 == 1 && kind_of(s, a0) != .WORD return;
    first := from;
    while is(s, first, "(") first += 1;   // where the compiler says the comparison starts
    type := Compared.UNKNOWN;
    if facts_are_complete(t) type = compared_type(t.facts, s.tokens[first]);
    if type == .NO_FLOAT return;
    if type == .UNKNOWN {
        problem(t, .UNDECIDED, .NAN_COMPARISON, at, "x != x is false for a NaN as a value on the official compiler. Whether this compares floats, or something with an operator of its own, isn't known here: for floats, write !(x == x)");
        return;
    }
    if left_calls || right_calls {
        problem(t, .REJECTED, .NAN_COMPARISON, at, "x != x is false for a NaN as a value on the official compiler: put the value in a variable, and write !(x == x)");
        return;
    }
    edit(t, .NAN_COMPARISON, s.tokens[from].start, s.tokens[from].start, "!(");
    edit(t, .NAN_COMPARISON, s.tokens[at].start, s.tokens[at].end, "==");
    edit(t, .NAN_COMPARISON, s.tokens[to - 1].end, s.tokens[to - 1].end, ")");
    changed(t, .NAN_COMPARISON, at, "x != x -> !(x == x)");
}

// What binds tighter than a comparison on both compilers. Bit operators aren't here: a float has none.
is_arithmetic :: (s: *Syntax, i: int) -> bool { return is(s, i, "+") || is(s, i, "-") || is(s, i, "*") || is(s, i, "/"); }

is_keyword :: (s: *Syntax, i: int) -> bool {
    for string.["if", "ifx", "then", "else", "while", "for", "return", "case", "defer", "xx", "inline", "no_inline", "using", "struct", "union", "enum", "push_context"] if is(s, i, it) return true;
    return false;
}

// The first token of the operand that ends before the operator at `at`, and whether there's a call in it.
operand_start :: (s: *Syntax, at: int) -> start: int, calls: bool {
    calls := false;
    i := at;
    while i > 0 {
        p := i - 1;
        if closes_here(s, p) {
            open := s.match[p];
            if is(s, open, ".{") || is(s, open, ".[") || is(s, open, "{") break;
            if has_call(s, open, p) calls = true;
            i = open;
            // `cast(T) x` and `f(x)`: the word before it belongs to it.
            if is(s, open, "(") && is_cast(s, open) { while !is(s, i, "cast") i -= 1; }
            continue;
        }
        kind := kind_of(s, p);
        if kind == .WORD || kind == .NUMBER {
            if is_keyword(s, p) break;
            // Two operands in a row: `for x y != y`.
            if i < at && (kind_of(s, i) == .WORD && !is(s, i, "cast") || kind_of(s, i) == .NUMBER) break;
        } else if !(is(s, p, ".") || is(s, p, ".*") || is_arithmetic(s, p)) break;
        i = p;
    }
    return i, calls;
}

// Just after the last token of the operand that starts after the operator at `at`.
operand_end :: (s: *Syntax, at: int) -> end: int, calls: bool {
    calls := false;
    complete := false;   // could the operand end here?
    i := at + 1;
    while i < s.tokens.count {
        if opens_here(s, i) {
            if is(s, i, ".{") || is(s, i, ".[") || is(s, i, "{") break;
            if complete && is(s, i, "(") && !(kind_of(s, i - 1) == .WORD || is(s, i - 1, ")") || is(s, i - 1, "]")) break;
            if has_call(s, i, s.match[i]) calls = true;
            was_cast := is(s, i, "(") && is_cast(s, i);
            i = s.match[i] + 1;
            complete = !was_cast;
            continue;
        }
        kind := kind_of(s, i);
        if kind == .WORD || kind == .NUMBER {
            if is_keyword(s, i) || complete && !is(s, i - 1, ".") break;   // what follows the condition of an `if` without braces
            complete = !is(s, i, "cast");
        } else if is(s, i, ".*") {
        } else if is(s, i, ".") || is_arithmetic(s, i) complete = false;
        else if is(s, i, ",") && is(s, i - 1, "cast") || (is(s, i, ",") && is_cast_flag(s, i)) { i += 2; continue; }   // cast,trunc(T)
        else break;
        i += 1;
    }
    return i, calls;
}

is_cast_flag :: (s: *Syntax, comma: int) -> bool {
    i := comma;
    while is(s, i, ",") {
        if is(s, i - 1, "cast") return true;
        if kind_of(s, i - 1) != .WORD return false;
        i -= 2;   // a flag before this one
    }
    return false;
}

// Is the bracket at `open` a call's, or is there one inside?
has_call :: (s: *Syntax, open: int, close: int) -> bool {
    for i: open..close-1 {
        if !is(s, i, "(") || is_cast(s, i) continue;
        if kind_of(s, i - 1) == .WORD && !is_keyword(s, i - 1) return true;
        if is(s, i - 1, ")") && !is_cast(s, s.match[i - 1]) || is(s, i - 1, "]") return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// TYPE_CAST

rule_type_cast :: (t: *Translator, at: int) {
    s := t.syntax;
    i := at + 1;
    while is(s, i, ",") i += 2;
    if !is(s, i, "(") || !is(s, i + 1, "Type") || s.match[i] != i + 2 return;
    known, from_pointer := false;
    if facts_are_complete(t) known, from_pointer = cast_to_type(t.facts, s.tokens[at]);
    if !known problem(t, .UNDECIDED, .TYPE_CAST, at, "a cast to Type, which the official compiler refuses from a *Type_Info, in code the compiler didn't check");
    else if from_pointer problem(t, .REJECTED, .TYPE_CAST, at, "a cast to Type from a pointer to its Type_Info: with the pointer in a variable, (cast(*Type) *info).* works on both");
}

// ---------------------------------------------------------------------------------------------------------------------
// CIRCULAR_TYPE_OF

rule_circular :: (t: *Translator, at: int) {
    s := t.syntax;
    if t.stack[t.stack.count - 1].kind != .STRUCT || !is(s, at + 1, "(") || !is(s, at - 1, ":") || kind_of(s, at - 2) != .WORD return;
    name := s.tokens[at - 2].text;
    for at+2..s.match[at + 1]-1 if is(s, it, name) && !is(s, it - 1, ".") {
        problem(t, .REJECTED, .CIRCULAR_TYPE_OF, at, tprint("the type of the member % is asked of its own name, which is the member itself there: name the type before the struct", name));
        return;
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// FORMAT_ARGUMENTS

rule_format :: (t: *Translator, at: int) {
    s := t.syntax;
    name := s.tokens[at].text;
    index := 0;
    if name == "print_to_builder" index = 1;
    else if !(name == "tprint" || name == "print" || name == "sprint" || name == "log") return;
    if !is(s, at + 1, "(") return;
    close := s.match[at + 1];
    end := find_outside_brackets(s, at + 2, close, ",,");

    format := -1;
    given := 0;
    number := 0;
    i := at + 2;
    while i < end {
        next := find_outside_brackets(s, i, end, ",");
        if number == index { if next != i + 1 || kind_of(s, i) != .STRING return; format = i; }
        else if number > index {
            if is(s, i, "..") return;   // an array of them
            if !(kind_of(s, i) == .WORD && is(s, i + 1, "=")) given += 1;
        }
        number += 1;
        i = next + 1;
    }
    if format < 0 return;
    wanted := arguments_of(s.tokens[format].text);
    if wanted == given return;
    whose := whose_procedure(t, at);
    if whose == .PROGRAM || whose == .UNKNOWN && declared_here(s, name) return;
    message := tprint("%: the format string takes % arguments and gets %", name, wanted, given);
    if wanted > given message = join(message, ". Two percent signs are two arguments: a sign is written \\\\ and % on both compilers",, temp);
    kind := Problem_Kind.UNPROBED;
    if whose == .UNKNOWN kind = .UNDECIDED;
    else if wanted > given && name == "tprint" kind = .REJECTED;
    problem(t, kind, .FORMAT_ARGUMENTS, at, message);
}

// How many arguments a format string, as written, takes: `%` the one after the last, and `%2` the second, after which `%` is the third. `%0` is a `%` too,
// for one with a digit after it.
arguments_of :: (text: string) -> int {
    next, most := 0;
    i := 0;
    while i < text.count {
        if text[i] == #char "\\" { i += 2; continue; }
        if text[i] != #char "%" { i += 1; continue; }
        i += 1;
        number := 0;
        while i < text.count && is_digit(text[i]) { number = number * 10 + text[i] - #char "0"; i += 1; }
        next = ifx number then number else next + 1;
        most = max(most, next);
    }
    return most;
}

// ---------------------------------------------------------------------------------------------------------------------
// Procedure headers, with PROCEDURE_ALIGN and C_CALL_VARARGS

// A `(` that may open a parameter list, as opposed to a call or an expression in parentheses.
may_be_parameters :: (s: *Syntax, i: int) -> bool {
    return is(s, i - 1, "::") || is(s, i - 1, ":=") || is(s, i - 1, "=") || is(s, i - 1, ":") || is(s, i - 1, ",") || is(s, i - 1, "(") || is(s, i - 1, "#type")
        || is(s, i - 1, "return") || is(s, i - 1, "inline") || is(s, i - 1, "no_inline")
        || (is(s, i - 1, "]") || is(s, i - 1, "*")) && is_signature(s, s.match[i] + 1);
}

// `[4] (x: int) -> int` or `*() #c_call`: after a call or a product, as in `a[4] (x)`, none of these can follow.
is_signature :: (s: *Syntax, after: int) -> bool {
    return is(s, after, "->") || is(s, after, "#c_call") || is(s, after, "#no_context") || is(s, after, "#align");
}

read_procedure :: (t: *Translator, open: int) {
    s := t.syntax;
    after := s.match[open] + 1;
    if is(s, after, "->") { check_parameters(t, open); read_returns(t, open, after); return; }
    if is(s, after, "{") {
        // `(x) {` is a procedure only where a value is declared: elsewhere it's a condition, as in `if a == (b) {`.
        if is(s, open - 1, "::") || is(s, open - 1, ":=") || is(s, open - 1, "=") || is(s, open - 1, ":") {
            check_parameters(t, open);
            p := New(Procedure);
            p.parameters = open;
            t.procedures[after] = p;
            t.braces[after] = .PROCEDURE;
        }
        return;
    }
    if kind_of(s, after) == .DIRECTIVE {
        check_parameters(t, open);
        p := New(Procedure);
        p.parameters = open;
        read_directives(t, p, after);
    }
}

check_parameters :: (t: *Translator, open: int) {
    check_header(t, open + 1, t.syntax.match[open]);
    rule_nested_parameters(t, open);
}

// From the `->` at `arrow`.
read_returns :: (t: *Translator, open: int, arrow: int) {
    s := t.syntax;
    p := New(Procedure);
    p.parameters = open;
    from := arrow + 1;
    i := from;
    while i < s.tokens.count {
        if is(s, i, "{") || is(s, i, ";") || is(s, i, "=>") || closes_here(s, i) break;
        if kind_of(s, i) == .DIRECTIVE {
            // One after a complete type belongs to the procedure, as `#expand` does, except in `-> a: int #must, b: int`.
            begins := is(s, i - 1, "->") || is(s, i - 1, ",") || is(s, i - 1, ":") || is(s, i - 1, "=") || is(s, i - 1, ":=") || is(s, i - 1, "*") || closes_here(s, i - 1) && is(s, i, "#type");
            if !begins && !(is(s, i, "#must") && is(s, i + 1, ",")) break;
        }
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    p.returns_from = from;
    p.returns_to = i;
    check_header(t, from, i);
    if is(s, from, "(") && s.match[from] == i - 1 { p.returns_from = from + 1; p.returns_to = i - 1; }
    at := p.returns_from;
    while at < p.returns_to {
        next := find_outside_brackets(s, at, p.returns_to, ",");
        name := "";
        if kind_of(s, at) == .WORD && (is(s, at + 1, ":") || is(s, at + 1, ":=")) {
            name = s.tokens[at].text;
            if is(s, at + 1, ":=") || find_outside_brackets(s, at, next, "=") < next p.has_defaults = true;
        }
        array_add(*p.return_names, name);
        if name && is_in_own_type(s, at, next) not_tried_like_type(t, at, "result");
        at = next + 1;
    }
    p.return_count = p.return_names.count;
    if p.return_count == 1 && is(s, p.returns_from, "void") && p.returns_to == p.returns_from + 1 p.return_count = 0;
    read_directives(t, p, i);
}

// What follows the signature, up to the body or the end of the declaration. Keeps `p` if there's a body.
read_directives :: (t: *Translator, p: *Procedure, from: int) {
    s := t.syntax;
    c_call, foreign := false;
    align := -1;
    i := from;
    kept := false;
    while i < s.tokens.count {
        if kind_of(s, i) == .DIRECTIVE {
            if s.tokens[i].text == {
                case "#c_call"; c_call = true;
                case "#foreign"; #through;
                case "#elsewhere"; foreign = true;
                case "#expand"; p.is_macro = true;
                case "#align"; align = i;
                case "#modify";
                    // Its body is a procedure of its own, returning bool and perhaps a message.
                    if is(s, i + 1, "{") { t.braces[i + 1] = .PROCEDURE; i = s.match[i + 1] + 1; continue; }
            }
            i += 1;
            continue;
        }
        if is(s, i, "{") {
            t.braces[i] = .PROCEDURE;
            t.procedures[i] = p;
            kept = true;
            break;
        }
        if is(s, i, ";") || is(s, i, ",") || is(s, i, "=") || is(s, i, "=>") || closes_here(s, i) break;
        if opens_here(s, i) i = s.match[i];
        i += 1;
    }

    if align >= 0 rule_align(t, align);

    if c_call && !foreign {
        for p.parameters+1..s.match[p.parameters]-1 if is(s, it, ":") && is(s, it + 1, "..") && s.match[p.parameters] == enclosing_close(s, it) {
            problem(t, .REJECTED, .C_CALL_VARARGS, p.parameters, "a variadic parameter on a #c_call procedure that isn't #foreign or #elsewhere: pass an array view, or a pointer and a count");
            break;
        }
    }
    if !kept { array_free(p.return_names); free(p); }
}

opens_here :: (s: *Syntax, i: int) -> bool { return s.match[i] > i; }
closes_here :: (s: *Syntax, i: int) -> bool { return s.match[i] >= 0 && s.match[i] < i; }

// The closing bracket of the innermost brackets around token `i`.
enclosing_close :: (s: *Syntax, i: int) -> int {
    j := i;
    while j < s.tokens.count {
        if closes_here(s, j) return j;
        j = ifx opens_here(s, j) then s.match[j] + 1 else j + 1;
    }
    return j;
}

rule_align :: (t: *Translator, at: int) {
    s := t.syntax;
    number := at + 1;
    simple := kind_of(s, number) == .NUMBER && s.tokens[number].text == "8" && (is(s, number + 1, ";") || is(s, number + 1, "=") || is(s, number + 1, ",") || kind_of(s, number + 1) == .NOTE);
    packed := false;
    for < t.stack {
        if it.kind == .PROCEDURE break;
        if it.kind == .STRUCT { packed = it.packed; break; }
    }
    if !simple || packed {
        problem(t, .REJECTED, .PROCEDURE_ALIGN, at, "#align on a procedure type, where removing it would change the layout: pad explicitly, or name the procedure type and align that");
        return;
    }
    // With the blanks before it, unless a comment stands there.
    start := s.tokens[at].start;
    while start > s.tokens[at - 1].end && (s.text[start - 1] == #char " " || s.text[start - 1] == #char "\t") start -= 1;
    edit(t, .PROCEDURE_ALIGN, start, s.tokens[number].end, ifx start == s.tokens[at - 1].end || is(s, number + 1, ";") then "" else " ");
    changed(t, .PROCEDURE_ALIGN, at, "#align 8 on a procedure type -> removed: a pointer is 8-byte aligned by itself");
}

// `struct (T: Type) #no_padding {`
mark_struct :: (t: *Translator, at: int) {
    s := t.syntax;
    packed := false;
    i := at + 1;
    while i < s.tokens.count {
        if is(s, i, "(") { check_header(t, i + 1, s.match[i], .UNPROBED, "among a struct's parameters"); i = s.match[i] + 1; continue; }
        if is(s, i, "#no_padding") packed = true;
        if is(s, i, "#modify") && is(s, i + 1, "{") { rule_struct_modify(t, i); t.braces[i + 1] = .PROCEDURE; i = s.match[i + 1] + 1; continue; }
        if is(s, i, "{") { if !is(s, at - 1, "#type") check_members(t, i); t.braces[i] = ifx packed then Brace.PACKED_STRUCT else .STRUCT; return; }
        if is(s, i, ";") || closes_here(s, i) return;
        i += 1;
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// SCOPE_IN_MACRO and MODULE_PARAMETERS_PLACE

rule_scope :: (t: *Translator, at: int) {
    s := t.syntax;
    in_procedure := nearest_procedure(t).kind == .PROCEDURE;
    // Inside an #if, whether it counts after it isn't clear, so it's taken for neither.
    if !in_procedure t.scope = ifx t.stack.count == 1 then s.tokens[at].text else "?";
    if !in_procedure return;
    if !t.stack[t.stack.count - 1].in_macro {
        // The official compiler's message says "only at toplevel", but only macros were probed.
        problem(t, .UNPROBED, .SCOPE_IN_MACRO, at, "a scope directive inside a procedure: the official compiler rejects it in a macro, and probably here");
        return;
    }
    start, end := s.tokens[at].start, s.tokens[at].end;
    if is(s, at + 1, ";") end = s.tokens[at + 1].end;
    // The whole line, if it has nothing else.
    indent, first_on_line := line_indent(s.text, start);
    after := end;
    while after < s.text.count && (s.text[after] == #char " " || s.text[after] == #char "\t" || s.text[after] == #char "\r") after += 1;
    if first_on_line && after < s.text.count && s.text[after] == #char "\n" {
        start -= indent.count;
        end = after + 1;
    } else if after < s.text.count && s.text[after] != #char "\n" && s.text[after - 1] != #char "\r" end = after;
    edit(t, .SCOPE_IN_MACRO, start, end, "");
    changed(t, .SCOPE_IN_MACRO, at, tprint("% in an #expand body -> removed: it has no effect there", s.tokens[at].text));
}

rule_module_parameters :: (t: *Translator, at: int) {
    if t.stack.count == 1 && !t.stack[0].in_statement_if return;
    problem(t, .REJECTED, .MODULE_PARAMETERS_PLACE, at, "#module_parameters inside #if or a block: put it at the module's top level");
}

// ---------------------------------------------------------------------------------------------------------------------
// NEW_INITIALIZED

// `position` is where `initialized` goes when it isn't named.
rule_new :: (t: *Translator, at: int, position: int) {
    s := t.syntax;
    if !is(s, at + 1, "(") return;
    name := s.tokens[at].text;
    close := s.match[at + 1];
    end := find_outside_brackets(s, at + 2, close, ",,");   // `,, temp` sets the context, it isn't an argument

    named, named_index, arguments := -1;
    arguments = 0;
    several := false;
    i := at + 2;
    while i < end {
        if kind_of(s, i) == .WORD && is(s, i + 1, "=") {
            if named >= 0 several = true;
            else { named = i; named_index = arguments; }
        }
        arguments += 1;
        i = find_outside_brackets(s, i, end, ",") + 1;
    }
    if named < 0 return;

    whose := whose_procedure(t, at);

    argument := s.tokens[named].text;
    if argument != "initialized" && whose == .PROGRAM return;
    if argument != "initialized" || named_index != position || arguments != position + 1 || several {
        problem(t, .UNPROBED, .NEW_INITIALIZED, at, tprint("% with the named argument \"%\": no probe has tried this call. By position, NewArray(count, T, false) and New(T, false) work on both", name, argument));
        return;
    }
    if whose != .STANDARD {
        problem(t, .UNDECIDED, .NEW_INITIALIZED, at, tprint("%(..., initialized = ...): the standard library's has no such parameter on the official compiler, but the compiler didn't say whose this is, or the program has a procedure of this name too", name));
        return;
    }
    after := s.tokens[named + 1].end;
    while s.text[after] <= 32 after += 1;
    edit(t, .NEW_INITIALIZED, s.tokens[named].start, after, "");
    changed(t, .NEW_INITIALIZED, at, tprint("%(..., initialized = x) -> %(..., x)", name, name));
}

// ---------------------------------------------------------------------------------------------------------------------
// LIBRARY_NAME

rule_library_name :: (t: *Translator, at: int) {
    s := t.syntax;
    system := is(s, at, "#system_library");
    i := at + 1;
    while is(s, i, ",") { if is(s, i + 1, "system") system = true; i += 2; }
    if !system || kind_of(s, i) != .STRING return;
    quoted := s.tokens[i].text;
    if quoted[0] != #char "\"" return;
    name := slice(quoted, 1, quoted.count - 2);
    base := path_filename(name);
    if !base || begins_with(base, "lib") return;
    os := current_os(t);
    if !(os & (OS_LINUX | OS_MACOS)) return;
    if is_unsure(t) {
        // `#if WIN { ... }`: the text doesn't say for which systems this is, but where the compiler saw it does.
        seen := 0;
        if facts_are_complete(t) && is(s, at - 1, "::") seen = library_systems(t.facts, s.tokens[at - 2]);
        if !seen {
            problem(t, .UNDECIDED, .LIBRARY_NAME, at, tprint("the system library \"%\" without its \"lib\", which the official compiler needs on Linux and macOS: the condition around it doesn't say which systems it's for", name));
            return;
        }
        os &= seen;
        if !(os & (OS_LINUX | OS_MACOS)) return;
    }

    for LIBRARY_NAMES if it == name {
        edit(t, .LIBRARY_NAME, s.tokens[i].start + 1, s.tokens[i].start + 1, "lib");
        changed(t, .LIBRARY_NAME, at, tprint("the system library \"%\" -> \"lib%\"", name, name));
        return;
    }
    framework := base[0] >= #char "A" && base[0] <= #char "Z";
    if os & OS_LINUX || !framework {
        problem(t, .UNPROBED, .LIBRARY_NAME, at, tprint("the system library \"%\" without its \"lib\", in code for %: probably \"lib%\", but no probe has tried it", name, system_names(os), name));
    }
}

system_names :: (os: int) -> string {
    names: [..] string;
    names.allocator = temp;
    if os & OS_LINUX array_add(*names, "Linux");
    if os & OS_MACOS array_add(*names, "macOS");
    if os & OS_WINDOWS array_add(*names, "Windows");
    return join(..names, " and ",, temp);
}

// ---------------------------------------------------------------------------------------------------------------------
// ENUM_VALUE, RESERVED_NAME, NAMED_LIKE_TYPE and STRUCT_MODIFY

RESERVED_PROBED :: string.["continue", "case"];
RESERVED :: string.["if", "ifx", "then", "else", "for", "while", "break", "return", "defer", "struct", "union", "enum", "enum_flags", "using", "cast", "xx", "null", "true", "false",
    "inline", "no_inline", "operator", "push_context", "remove", "interface", "size_of", "type_of", "code_of", "is_constant", "initializer_of", "type_info", "void", "context"];

rule_enum :: (t: *Translator, at: int) {
    s := t.syntax;
    open := at + 1;
    while open < s.tokens.count && !is(s, open, "{") {
        if is(s, open, ";") || closes_here(s, open) || is(s, open, "=") return;
        open += 1;
    }
    if open >= s.tokens.count return;
    starts := true;
    i := open + 1;
    while i < s.match[open] {
        if starts && kind_of(s, i) == .WORD && (is(s, i + 1, "::") || is(s, i + 1, "=") || is(s, i + 1, ";") || is(s, i + 1, "}") || kind_of(s, i + 1) == .NOTE) {
            check_reserved(t, i);
            if is(s, i + 1, "=") {
                edit(t, .ENUM_VALUE, s.tokens[i + 1].start, s.tokens[i + 1].end, "::");
                changed(t, .ENUM_VALUE, i, tprint("% = in an enum -> % ::", s.tokens[i].text, s.tokens[i].text));
            }
        }
        starts = is(s, i, ";") || is(s, i, "{") || is(s, i, "}") || kind_of(s, i) == .NOTE && starts;
        i = ifx opens_here(s, i) && !is(s, i, "{") then s.match[i] + 1 else i + 1;   // the braces of an #if hold members
    }
}

// The members that stand directly in the struct.
check_members :: (t: *Translator, open: int) {
    s := t.syntax;
    i := open + 1;
    while i < s.match[open] {
        if kind_of(s, i) == .WORD && (is(s, i - 1, "{") || is(s, i - 1, ";") || is(s, i - 1, "}") || is(s, i - 1, ",") || kind_of(s, i - 1) == .NOTE) && (is(s, i + 1, ":") || is(s, i + 1, "::") || is(s, i + 1, ":=")) {
            check_reserved(t, i);
            if is_in_own_type(s, i, s.match[open]) {
                if is(s, i + 2, s.tokens[i].text) && (is(s, i + 3, ";") || is(s, i + 3, "=")) problem(t, .REJECTED, .NAMED_LIKE_TYPE, i, tprint("the member % has the name of its type, which is a circular dependency there: a second name for the type, declared outside, works", s.tokens[i].text));
                else not_tried_like_type(t, i, "member");
            }
        }
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
}

check_reserved :: (t: *Translator, at: int) {
    name := t.syntax.tokens[at].text;
    for RESERVED_PROBED if it == name problem(t, .REJECTED, .RESERVED_NAME, at, tprint("a member named %, which is a reserved word: give it another name, here and where it's used", name));
    for RESERVED if it == name problem(t, .UNPROBED, .RESERVED_NAME, at, tprint("a member named %, which is a keyword: the official compiler rejects `continue` and `case` here, and no probe has tried this one", name));
}

rule_named_like_type :: (t: *Translator, open: int) {
    s := t.syntax;
    close := s.match[open];
    from := open + 1;
    while from < close {
        to := find_outside_brackets(s, from, close, ",");
        at := from;
        while is(s, at, "$") || is(s, at, "$$") || is(s, at, "using") at += 1;
        if kind_of(s, at) == .WORD && (is(s, at + 1, ":") || is(s, at + 1, ":=")) {
            value := ifx is(s, at + 1, ":=") then at + 2 else find_outside_brackets(s, at + 2, to, "=");
            for i: at+2..to-1 {
                // Not a member `a.name`, nor a parameter of its own procedure type.
                if kind_of(s, i) != .WORD || s.tokens[i].text != s.tokens[at].text || is(s, i - 1, ".") || is(s, i + 1, ":") || is(s, i + 1, ":=") continue;
                if i < value problem(t, .REJECTED, .NAMED_LIKE_TYPE, at, tprint("the parameter % has the name of its type, which the official compiler takes for the parameter itself", s.tokens[at].text));
                else problem(t, .UNPROBED, .NAMED_LIKE_TYPE, at, tprint("the parameter % has its own name in its default value, which the official compiler may take for the parameter itself", s.tokens[at].text));
                break;
            }
        }
        from = to + 1;
    }
}

// The end of a type that starts at `from`: before the value, the next member or the end.
type_end :: (s: *Syntax, from: int, limit: int) -> int { return find_outside_brackets(s, from, limit, "=", ";", ":", ",", "{"); }

// Is the name of the declaration at `at` in its own type, not as a member of something, nor as the name of a parameter?
is_in_own_type :: (s: *Syntax, at: int, limit: int) -> bool {
    if !is(s, at + 1, ":") return false;
    for i: at+2..type_end(s, at + 2, limit)-1 {
        if is(s, i - 2, "type_of") && is(s, i - 1, "(") continue;   // CIRCULAR_TYPE_OF
        if kind_of(s, i) == .WORD && s.tokens[i].text == s.tokens[at].text && !is(s, i - 1, ".") && !is(s, i + 1, ":") && !is(s, i + 1, ":=") return true;
    }
    return false;
}

// At the start of a statement.
rule_declaration :: (t: *Translator, at: int) {
    s := t.syntax;
    frame := *t.stack[t.stack.count - 1];
    if nearest_procedure(t).kind == .PROCEDURE && frame.kind != .STRUCT && is_in_own_type(s, at, s.tokens.count) not_tried_like_type(t, at, "variable");
    if frame.kind == .FILE && t.scope != "#scope_file" && t.scope != "#scope_module" && is(s, at + 1, "::") {
        for SHARED_NAMES if it == s.tokens[at].text {
            problem(t, .UNDECIDED, .SHARED_NAME, at, tprint("% is also in a standard module of the official compiler (Math): a program that imports both doesn't compile there", it));
        }
    }
}

SHARED_NAMES :: string.["Complex"];

not_tried_like_type :: (t: *Translator, at: int, what: string) {
    problem(t, .UNPROBED, .NAMED_LIKE_TYPE, at, tprint("the % % has the name of its type: the official compiler rejects that for a parameter, and no probe has tried this", what, t.syntax.tokens[at].text));
}

rule_exists_import :: (t: *Translator, at: int, body: int) {
    s := t.syntax;
    if nearest_procedure(t).kind == .PROCEDURE || !is(s, body, "{") return;
    asks := false;
    for i: at..body-1 if is(s, i, "#exists") asks = true;
    if !asks return;
    // Through all the branches.
    i := body;
    while is(s, i, "{") {
        for k: i+1..s.match[i]-1 {
            if !is(s, k, "#import") || is(s, k - 1, "::") || is(s, k - 1, ":") continue;
            problem(t, .UNPROBED, .EXISTS_IMPORT, k, "an import without a name under an #if with #exists: it could bring the name that is asked about, and then the official compiler can't settle either. Import it outside, or give it a name");
            return;
        }
        i = s.match[i] + 1;
        if !is(s, i, "else") return;
        i += 1;
        if is(s, i, "#if") i = condition_end(s, i + 1);
    }
}

rule_long_number :: (t: *Translator, at: int) {
    text := t.syntax.tokens[at].text;
    if !t.facts || count_digits(text) < 8 || !is_in_float32_arithmetic(t.facts, t.syntax.tokens[at]) return;
    problem(t, .REJECTED, .LONG_NUMBER, at, tprint("% in float32 arithmetic: with that many digits it's a float64 on the official compiler, and so is the result. Cast the number or the result", text));
}

// Without zeros in front, those at the end of the part after the point, and the exponent. 8388608.0 has seven, and is a float32 there; 0.12345678 and 16777216.0 have eight, and are float64s.
count_digits :: (text: string) -> int {
    if begins_with(text, "0x") || begins_with(text, "0b") || begins_with(text, "0h") return 0;
    count, zeros := 0;
    after_point := false;
    for text {
        if it == #char "e" || it == #char "E" break;
        if it == #char "." after_point = true;
        if is_digit(it) && (count || it != #char "0") count += 1;
        if is_digit(it) && after_point && count zeros = ifx it == #char "0" then zeros + 1 else 0;
    }
    return count - zeros;
}

rule_struct_modify :: (t: *Translator, at: int) {
    s := t.syntax;
    for i: at+2..s.match[at + 1] {
        if !is(s, i, "return") || is(s, i + 1, "true") && (is(s, i + 2, ";") || is(s, i + 2, ",")) continue;
        problem(t, .UNDECIDED, .STRUCT_MODIFY, at, "#modify on a struct that can return false: where an overload with this struct doesn't fit, the official compiler stops there instead of trying the next");
        return;
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// INTEGER_TO_FLOAT and ARRAY_LITERAL

// At the first token of an expression, or the `xx` before one.
rule_integer_to_float :: (t: *Translator, at: int) {
    if !t.facts return;
    s := t.syntax;
    number, found := integer_to_float(t.all_facts, t.facts, s.tokens[at], current_os(t) & (OS_WINDOWS | OS_LINUX | OS_MACOS));
    if !found return;
    what := ifx number.form == .AUTO then "xx, which takes its type only from what it stands beside, and here that's an integer" else "an integer where a float is wanted";
    if number.type == "differs" || !facts_are_complete(t) {
        problem(t, .UNDECIDED, .INTEGER_TO_FLOAT, at, tprint("%, in a polymorphic procedure, or not for every system: cast it", what));
        return;
    }
    exact := true;
    for number.exact {
        known, value := constant_value(t.all_facts, it);
        if !known || value > LARGEST_EXACT || value < -LARGEST_EXACT exact = false;
    }
    if number.form == .COMPOUND || !exact && number.type == "float32" {
        problem(t, .REJECTED, .INTEGER_TO_FLOAT, at, tprint("% (%): cast the whole of it", what, number.type));
        return;
    }
    end := ifx number.form == .AUTO then s.tokens[at].end else s.tokens[at].start;
    edit(t, .INTEGER_TO_FLOAT, s.tokens[at].start, end, sprint(ifx number.form == .AUTO then "cast(%)" else "cast(%) ", number.type));
    changed(t, .INTEGER_TO_FLOAT, at, tprint("% -> cast to %", what, number.type));
}

rule_array_literal :: (t: *Translator, at: int) {
    if t.facts && is_array_literal(t.facts, t.syntax.tokens[at]) {
        problem(t, .REJECTED, .ARRAY_LITERAL, at, ".{} for an array that isn't a view: use a variable declared without a value");
    }
}

// Does it hold anything but declarations? Then numbers may meet in it, and only the compiler can say how. Not for declarations alone, as in a raw module.
has_code :: (t: *Translator) -> bool {
    s := t.syntax;
    for s.tokens {
        if is(s, it_index, "{") && t.braces[it_index] == .PROCEDURE return true;
        if is(s, it_index, "=") && kind_of(s, it_index + 1) != .NUMBER return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// JACKET_ONLY

check_import :: (t: *Translator, at: int) {
    s := t.syntax;
    if kind_of(s, at + 1) != .STRING return;   // #import,dir and #import,file name the program's own
    module := slice(s.tokens[at + 1].text, 1, s.tokens[at + 1].text.count - 2);
    if begins_with(module, "Extensions/") problem(t, .MISSING, .JACKET_ONLY, at, tprint("the module \"%\" is Jacket's (entry 28)", module));
    else if module == "Jai_Lexer" problem(t, .MISSING, .JACKET_ONLY, at, "Jai_Lexer's eat_token behaves differently on the official compiler (entry 27, probe jai_lexer_fields)");
}

check_load :: (t: *Translator, at: int) {
    s := t.syntax;
    if is(s, at + 1, ",") problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("#load,% is Jacket's (entry 16)", s.tokens[at + 2].text));
}

check_static_switch :: (t: *Translator, at: int, body: int) {
    if is(t.syntax, body - 1, "==") && is(t.syntax, body, "{") problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, "a static switch, #if x == { case ... }: no code for the official compiler uses one (entry 20)");
}

check_missing_note :: (t: *Translator, at: int) {
    text := t.syntax.tokens[at].text;
    for MISSING_NOTES {
        if !begins_with(text, it) continue;
        rest := slice(text, it.count, text.count - it.count);
        if rest && rest[0] != #char "(" && rest[0] != #char "," && rest[0] != #char ";" continue;
        problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("the note % means something to Jacket's compiler only (entries 23 and 24)", it));
    }
}

check_missing_name :: (t: *Translator, at: int) {
    s := t.syntax;
    text := s.tokens[at].text;
    if is(s, at - 1, "(") && is(s, at - 2, "#exists") return;
    for MISSING_NAMES {
        if it.name != text continue;
        whose := whose_procedure(t, at);
        if whose == .PROGRAM || whose == .UNKNOWN && declared_here(s, text) return;
        problem(t, ifx it.probed then Problem_Kind.MISSING else .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("% is Jacket's (%)", text, it.instead));
        return;
    }
}

// True if the name is one of the replacements', whatever came of it.
rule_replacement :: (t: *Translator, at: int) -> bool {
    s := t.syntax;
    for t.replacements {
        if it.name != s.tokens[at].text || !is(s, at + 1, "(") continue;
        first := expression_start(s, at);
        if whose_procedure(t, at) != .STANDARD {
            problem(t, .UNDECIDED, .REPLACEMENT, at, tprint("% has a replacement, but the compiler didn't say whose this is", it.name));
            return true;
        }
        edit(t, .REPLACEMENT, s.tokens[first].start, s.tokens[at].end, copy_string(it.with));
        changed(t, .REPLACEMENT, at, tprint("% -> %", it.name, it.with));
        return true;
    }
    return false;
}

// Whose the procedure called at token `at` is. The compiler says so for a call by name. For `B.New(...)` it doesn't say what
// was called, but there `B :: #import "Basic";`, the file's only declaration of `B`, does.
whose_procedure :: (t: *Translator, at: int) -> Whose {
    s := t.syntax;
    first := expression_start(s, at);
    if facts_are_complete(t) {
        whose := called_procedure(t.all_facts, t.facts, s.tokens[first]);
        if whose != .UNKNOWN return whose;
    }
    if first != at - 2 return .UNKNOWN;
    module := "";
    for s.tokens {
        if it.kind != .WORD || it.text != s.tokens[first].text || is(s, it_index - 1, ".") continue;
        if is(s, it_index + 1, ":") || is(s, it_index + 1, ":=") || is(s, it_index + 1, ",") return .UNKNOWN;
        if !is(s, it_index + 1, "::") continue;
        if module || !is(s, it_index + 2, "#import") || kind_of(s, it_index + 3) != .STRING return .UNKNOWN;
        module = s.tokens[it_index + 3].text;
    }
    return ifx module == "\"Basic\"" then Whose.STANDARD else .UNKNOWN;
}

// The first token of `Basic.New`, given its last: where the compiler says the call starts.
expression_start :: (s: *Syntax, at: int) -> int {
    first := at;
    while is(s, first - 1, ".") && kind_of(s, first - 2) == .WORD first -= 2;
    return first;
}

// Does the file declare the name itself, other than as a compiler's intrinsic?
declared_here :: (s: *Syntax, name: string) -> bool {
    for s.tokens {
        if it.kind != .WORD || it.text != name continue;
        if !(is(s, it_index + 1, "::") || is(s, it_index + 1, ":") || is(s, it_index + 1, ":=")) continue;
        end := find_outside_brackets(s, it_index + 2, s.tokens.count, ";", "{");
        intrinsic := false;
        for i: it_index+2..end-1 if is(s, i, "#intrinsic") intrinsic = true;
        if !intrinsic return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// The conditions of #if

// `#exists(BUILD_OS)` or `#exists(float16)`, alone or with more conditions after `&&`. Only Jacket has the name, so no other compiler looks inside: the probe exists_builtin
// of round 6 shows that #exists of a name nobody declares is false on the official one.
holds_only_on_jacket :: (s: *Syntax, from: int, to: int) -> bool {
    if !(is(s, from, "#exists") && is(s, from + 1, "(") && kind_of(s, from + 2) == .WORD && is(s, from + 3, ")")) return false;
    missing := false;
    for MISSING_NAMES if it.probed || it.name == "BUILD_OS" if is(s, from + 2, it.name) missing = true;
    if !missing return false;
    if from + 4 == to return true;
    return is(s, from + 4, "&&") && find_outside_brackets(s, from + 4, to, "||") == to;
}

// Where the condition starting at `from` ends: at its `{`, or where the statement it guards starts.
condition_end :: (s: *Syntax, from: int) -> int {
    i := from;
    while i < s.tokens.count {
        if is(s, i, "{") || is(s, i, ";") return i;
        if opens_here(s, i) {
            // `name(...)` after a complete operand is a call, the guarded statement.
            i = s.match[i] + 1;
            continue;
        }
        if i > from && ends_operand(s, i - 1) {
            // Two operands in a row: the second starts the statement.
            kind := kind_of(s, i);
            if kind == .WORD || kind == .DIRECTIVE return i;
        }
        i += 1;
    }
    return i;
}

ends_operand :: (s: *Syntax, i: int) -> bool {
    kind := kind_of(s, i);
    if kind == .WORD return !(is(s, i, "ifx") || is(s, i, "then") || is(s, i, "else") || is(s, i, "xx"));
    if kind == .NUMBER || kind == .STRING return true;
    return closes_here(s, i) || is(s, i, ".*");
}

// True, false or unknown.
Truth :: enum u8 { NO; YES; UNKNOWN; }

Condition :: struct {
    s: *Syntax;
    at, end: int;
    os: int;
    strange: bool;   // has it something that wasn't understood, and may say more about the system? `CPU == .X64` and `#exists(BUILD_OS)` don't
}

// The systems for which the condition may be true, those for which it surely is, and whether it may be for fewer: `(OS) == .WINDOWS`, `WIN`, and the `OS ==` of a static switch
// aren't understood here.
systems_of :: (s: *Syntax, from: int, to: int) -> maybe: int, surely: int, strange: bool {
    maybe, surely := 0;
    strange := false;
    for os: int.[OS_WINDOWS, OS_LINUX, OS_MACOS, OS_OTHER] {
        c := Condition.{s = s, at = from, end = to, os = os};
        v := read_or(*c);
        if v != .NO maybe |= os;
        if v == .YES surely |= os;
        if c.strange || c.at < c.end strange = true;
    }
    return maybe, surely, strange;
}

at_token :: (c: *Condition, text: string) -> bool { return c.at < c.end && is(c.s, c.at, text); }

read_or :: (c: *Condition) -> Truth {
    v := read_and(c);
    while at_token(c, "||") {
        c.at += 1;
        w := read_and(c);
        if v == .YES || w == .YES v = .YES;
        else if v == .UNKNOWN || w == .UNKNOWN v = .UNKNOWN;
    }
    return v;
}

read_and :: (c: *Condition) -> Truth {
    v := read_operand(c);
    while at_token(c, "&&") {
        c.at += 1;
        w := read_operand(c);
        if v == .NO || w == .NO v = .NO;
        else if v == .UNKNOWN || w == .UNKNOWN v = .UNKNOWN;
    }
    return v;
}

read_operand :: (c: *Condition) -> Truth {
    s := c.s;
    if at_token(c, "!") {
        c.at += 1;
        v := read_operand(c);
        if v == .YES return .NO;
        if v == .NO return .YES;
        return .UNKNOWN;
    }
    start := c.at;
    if at_token(c, "(") {
        close := s.match[c.at];
        inner := Condition.{s = s, at = c.at + 1, end = close, os = c.os};
        v := read_or(*inner);
        c.at = close + 1;
        if operand_ends(c) && inner.at == close { if inner.strange c.strange = true; return v; }
    } else if at_token(c, "OS") && (is(s, c.at + 1, "==") || is(s, c.at + 1, "!=")) && is(s, c.at + 2, ".") && kind_of(s, c.at + 3) == .WORD {
        named := OS_OTHER;
        if s.tokens[c.at + 3].text == {
            case "WINDOWS"; named = OS_WINDOWS;
            case "LINUX";   named = OS_LINUX;
            case "MACOS";   named = OS_MACOS;
        }
        equal := is(s, c.at + 1, "==");
        c.at += 4;
        if operand_ends(c) {
            if named == OS_OTHER && c.os == OS_OTHER return .UNKNOWN;   // two other systems may or may not be the same
            return ifx (named == c.os) == equal then Truth.YES else .NO;
        }
    }
    // Anything else is unknown: skip to the next `&&` or `||`.
    c.at = start;
    while c.at < c.end && !operand_ends(c) {
        c.at = ifx opens_here(s, c.at) then s.match[c.at] + 1 else c.at + 1;
    }
    about_cpu := c.at == start + 4 && is(s, start, "CPU") && (is(s, start + 1, "==") || is(s, start + 1, "!=")) && is(s, start + 2, ".") && kind_of(s, start + 3) == .WORD;
    if !about_cpu && !holds_only_on_jacket(s, start, c.at) c.strange = true;
    return .UNKNOWN;
}

operand_ends :: (c: *Condition) -> bool { return c.at >= c.end || is(c.s, c.at, "&&") || is(c.s, c.at, "||"); }
