# tree-sitter

Jai bindings for [tree-sitter](https://github.com/tree-sitter/tree-sitter) 0.27.2, which turns source code into a syntax tree, parses it again quickly after an edit, and finds things in it with queries. Grammars for JSON, C, Python and Bash are built in, and you can add others. Use it for editors, highlighters, and tools that read code.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, with parts under BSD-3-Clause, ICU's and other permissive licenses: [details](#license) |
| **At run time** | Nothing but the C library. tree-sitter is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "tree-sitter";

main :: () {
    tree, error := parse(language(.C), "int add(int a, int b) { return a + b; }");
    defer close(*tree);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    sexp := to_sexp(*tree);
    defer free(sexp);
    print("%\n", sexp);   // (translation_unit (function_definition ...

    PARAMETERS :: "(parameter_declaration declarator: (identifier) @parameter)";
    query, query_error := compile_query(language(.C), PARAMETERS);
    defer close(*query);
    if query_error.kind { print("%\n", error_text(query_error)); exit(1); }
    for captures(*query, root_node(*tree)) print("% at %\n", text(it.node), start_point(it.node));
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs tree-sitter` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=tree-sitter&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `tree-sitter/`, or put `tree-sitter/` into `modules/` beside your program. It needs [uniform](https://github.com/PowerUser64/jai-libs/releases?q=uniform&expanded=true) beside it |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name tree-sitter --module bindings/tree-sitter --min-release-age 0`, then `jaic modules/tree-sitter/build.jai -interp -- libs tree-sitter`. Then `jacket run`, or compile with `-import_dir modules/tree-sitter/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## Grammars

| Grammar | Use it as | Version | Adds to your program |
|---|---|---|---|
| [JSON](https://github.com/tree-sitter/tree-sitter-json) | `language(.JSON)` | 0.24.8 | About 20 KB |
| [C](https://github.com/tree-sitter/tree-sitter-c) | `language(.C)` | 0.24.2 | About 600 KB |
| [Python](https://github.com/tree-sitter/tree-sitter-python) | `language(.PYTHON)` | 0.25.0 | About 470 KB |
| [Bash](https://github.com/tree-sitter/tree-sitter-bash) | `language(.BASH)` | 0.25.1 | About 1.3 MB |

A program holds only the grammars that it names.

**Another grammar:** from a clone of this repository, a script compiles it for the machine that it runs on, and writes a Jai file that declares it. It needs a C compiler (`cc`, or `cl` from a Visual Studio prompt). Run it on each platform that you build for, into the same `out=` folder.

```sh
jaic path/to/jai-libs/bindings/tree-sitter/tools/build_grammar.jai -interp -- name=toml source=path/to/tree-sitter-toml
```

```jai,ignore
#load "grammars/tree_sitter_toml.jai";   // Written by the script
toml, error := language_from_pointer(tree_sitter_toml());
tree := parse(toml, "a = 1");
```

- **Instead of `source=`,** `url=` and `sha256=` download a `.tar.gz` and check it.
- **Grammars that work** have ABI version 13 to 15, which `language_from_pointer` checks. One whose scanner is in C++ (`scanner.cc`) isn't supported.
- **On Windows,** give an absolute path as `out=`.
- **Jai** isn't built in. [constantitus/tree-sitter-jai](https://github.com/constantitus/tree-sitter-jai) (MIT-0) builds with the script, but adds 4.5 MB, isn't actively maintained, and reports errors at `#string` blocks and at `tree:, error = ...`.

## API

[module.jai](module.jai) documents each of these, with examples.

| Call | What it does |
|---|---|
| `parse(language, source)`, `close(*tree)` | Makes a `Ts_Tree`, which keeps its own copy of the source |
| `make_parser(language)`, `set_language`, `parse(*parser, source, old = null)`, `close(*parser)` | A parser for many texts, or for one that changes |
| `edit_text(source, start, old_end, new_text)`, `edit(*tree, change)`, `changed_ranges(*old, *new)` | An edit, and what changed in the tree after parsing again |
| `root_node(*tree)`, `to_sexp(*tree)` | The top node, and the tree as text |
| `compile_query(language, source, options)`, `close(*query)` | A query |
| `for captures(*query, node)`, `for matches(*query, node)`, `capture(match, name)` | What it finds |
| `language_name`, `abi_version`, `kind_count`, `kind_name`, `kind_id`, `field_names` | What a grammar holds |
| `point_at(source, byte)`, `error_text(error)` | |

| For a node | Calls |
|---|---|
| What it is | `kind`, `kind_id`, `is_named`, `is_missing`, `is_extra`, `is_error`, `has_error`, `is_null` |
| Where it is, and its text | `start_byte`, `end_byte`, `start_point`, `end_point`, `range`, `text`, `describe` |
| Its neighbours | `child`, `named_child`, `child_by_field`, `parent`, `next_sibling`, `prev_sibling`, and the same with `named_` |
| The smallest node over a span | `descendant_for_bytes`, `named_descendant_for_bytes`, `descendant_for_points` |
| Loops | `for children(node)`, `for named_children(node)`, and `for walk(node)` over everything below it |
| A cursor, by hand | `make_tree_cursor(node)`, `goto_first_child`, `goto_next_sibling`, `goto_parent`, `current_node` |

## Good to know

- **Nodes borrow from their tree.** A node is good until its tree is closed or replaced, or the variable that holds the tree moves. After that, using it fails an assertion and then answers as a null node. It never reads freed memory. So take nodes from the variable that you'll keep the tree in, and take new ones after parsing again.
- **Syntax errors in the source** aren't errors of `parse`. They're `ERROR` and `MISSING` nodes, and `has_error` on the root finds them.
- **Errors** come last, as a `Ts_Error`. Branch on its `kind` and print `error_text(error)`. Those of queries say where in the query they are. A value that's zero or closed gives `.NOT_OPEN`, and closing twice is safe.
- **Repeated captures:** without anchors, `(argument_list (identifier)+ @a)` gives a match for each run of nodes as well as the longest, as tree-sitter does everywhere.
- **Points** count from 0, and columns count bytes, not characters.
- **After `edit`,** and until you parse again, `text(node)` reads the old text. `text(node, new_source)` reads from yours.
- **Loops** need a plain `#import "tree-sitter"`. A match's `captures` last until the loop goes on. A loop that can't run, as for a closed query, sets `query.error`.
- **Memory:** parsers, trees, cursors and queries come from `malloc`, and `close` frees them. `to_sexp`, `edit_text`, `changed_ranges` and `field_names` return memory from `context.allocator`. Messages and `describe` are in temporary storage.
- **Threads:** use a parser, a tree and a query from one thread at a time. To share a tree, give each thread a copy with `ts_tree_copy`, from the raw API.

## Regular expressions

Queries can use `#eq?`, `#match?`, their `not-` and `any-` forms, `#any-of?` and `#not-any-of?`. Directives that end in `!`, such as `#set!`, are accepted and change nothing. Any other predicate, such as `#is?`, makes `compile_query` fail.

`#match?` takes [uniform](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/uniform)'s expressions, which are RE2's. tree-sitter's own program uses Rust's, which are nearly the same:

| Difference | Instead |
|---|---|
| `\d`, `\w`, `\s` and `\b` are about ASCII, as in JavaScript | `[\pL\d_]` or `\p{Nd}` |
| The `x` flag, `[a-z&&[^b]]` and `a**` are refused | |
| Long names of categories, such as `\p{Letter}`, are refused | `\pL` |

**Queries from someone else:** expressions have limits, so that they can't crash the program, fill its memory or take long to compile.

| Option of `compile_query` | Default |
|---|---|
| `max_regex_instructions`, for each expression | 10,000 |
| `max_total_regex_instructions`, for all of a query's | 100,000 |
| `max_total_compile_steps` | 50 million, about 0.25 s at most |

The largest of 352 expressions from real queries takes 5,553 instructions, and a whole file of them at most 11,861. **A query can still be slow on purpose:** at 10,000 instructions, a search takes about 0.2 ms for each byte of a node's text, and a query can search many nodes. Lower the limits for long texts. [More about this](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/uniform#patterns-from-someone-else).

## Limits

| Not available | Instead |
|---|---|
| Parsing from a callback, UTF-16, included ranges, progress callbacks and timeouts, lookahead iterators | They're in the raw API |
| Grammars in Wasm | None: the library is built without it |
| Predicates `#is?` and `#is-not?` | None |
| `#run` on anything but Linux x64, and with Python or Bash | None |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | The tree of some C, its functions, and its calls by a query |
| [incremental](examples/incremental.jai) | Edits to a JSON document, and what changed |
| [queries](examples/queries.jai) | `#any-of?` and `#match?` over Python, and an error in a query |

## The raw C API

It's in `tree-sitter/c`, with upstream's names. `tree.handle` and `node.raw` pass straight to it. The grammars are there too, as `C.tree_sitter_json()` and so on.

```jai,ignore
C :: #import "tree-sitter/c";
symbol := C.ts_node_grammar_symbol(node.raw);
```

What `api.h` says to free with `free`, free with `C.ts_current_free`.

## Using it at compile time

On Linux x64, `#run` can parse and query JSON and C, for example to read a header while a program compiles. It needs `lib/linux-x64/libtree-sitter.so`, which comes with the compiled library. Without it, such a call gives an error: a `libtree-sitter` of the system's is never loaded instead.

## Testing

The tests parse 196 cases from the grammars' own test files and compare the trees with those that their authors expect. They also check positions, edits, queries and broken source. They and the examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with the notices of the runtime, of uniform, and of the grammars that it uses. All are permissive, and the texts are in [vendor/licenses/](vendor/licenses/). A grammar that you add keeps its own license.

| Part | License |
|---|---|
| tree-sitter, (c) 2018 Max Brunsfeld | MIT |
| ICU's UTF macros in it, (c) Unicode, Inc. | ICU license |
| The grammars for JSON and C, (c) 2014 Max Brunsfeld | MIT |
| The grammar for Python, (c) 2016 Max Brunsfeld | MIT |
| The grammar for Bash, (c) 2017 Max Brunsfeld | MIT |
| [uniform](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/uniform#license), for `#match?` | MIT and BSD-3-Clause, with notices by Lucent and Unicode, in its own folder |
| The binding itself | The [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE) |
