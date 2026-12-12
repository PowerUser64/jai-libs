# tree-sitter for Jai

Bindings for [tree-sitter](https://github.com/tree-sitter/tree-sitter) 0.27.2, the incremental parsing library: it turns source code into a concrete syntax tree, re-parses quickly after an edit and says which parts changed, and runs structural queries over the tree. Grammars for JSON, C, Python and Bash are built in, and any other grammar can be compiled into a small archive of its own with one command. Linked statically, C only, with no system dependencies.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs tree-sitter` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "tree-sitter";

main :: () {
    tree, error := parse(language(.C), "int add(int a, int b) { return a + b; }");
    defer close(*tree);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    sexp := to_sexp(*tree);
    defer free(sexp);
    print("%\n", sexp);   // (translation_unit (function_definition type: (primitive_type) ...

    query, query_error := compile_query(language(.C), "(parameter_declaration declarator: (identifier) @parameter)");
    defer close(*query);
    if query_error.kind { print("%\n", error_text(query_error)); exit(1); }
    for captures(*query, root_node(*tree)) print("% at %\n", text(it.node), start_point(it.node));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/incremental.jai -import_dir .. -exe examples/incremental.bin && ./examples/incremental.bin
jaic examples/queries.jai -import_dir .. -exe examples/queries.bin && ./examples/queries.bin
jacket test
```

`hello` parses some C, prints its tree, walks it for function definitions and finds calls with a query. `incremental` edits a JSON document several times, re-parsing after each edit and printing the changed ranges. `queries` runs queries with `#any-of?` and `#match?` over Python, and shows a query error. None needs arguments or files.

## Getting it into a project

1. Copy this folder, `bindings/tree-sitter/`, and [`libs/uniform/`](../../libs/uniform/README.md), which evaluates `#match?`, into `modules/` beside your program. They need nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name tree-sitter --module bindings/tree-sitter`, and `--name uniform --module libs/uniform`, then `jacket run`.

The module's name has a hyphen, and `#import "tree-sitter"` works as written.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: `cc` on Linux, Xcode Command Line Tools on macOS, MSVC Build Tools on Windows. Nothing at run time beyond the C library. The archive is C only, so no C++ runtime is involved.

## Grammars

| Grammar | `language(...)` | Version | ABI | In a program that uses it |
|---|---|---|---|---|
| [JSON](https://github.com/tree-sitter/tree-sitter-json) | `.JSON` | 0.24.8 | 14 | about 20 KB |
| [C](https://github.com/tree-sitter/tree-sitter-c) | `.C` | 0.24.2 | 15 | about 600 KB |
| [Python](https://github.com/tree-sitter/tree-sitter-python) | `.PYTHON` | 0.25.0 | 15 | about 470 KB |
| [Bash](https://github.com/tree-sitter/tree-sitter-bash) | `.BASH` | 0.25.1 | 15 | about 1.3 MB |

These four are tree-sitter's own grammars, MIT licensed like the runtime, and between them cover a data format, a systems language, a scripting language and the shell. Each is its own member of the archive, and `language(.JSON)` takes the grammar as a compile-time argument, so a program links only the grammars it names. On linux-x64 a stripped program parsing JSON is 540 KB, and one using all four 2.9 MB; a grammar it doesn't name isn't in it at all (checked with `nm`).

### Another grammar

`tools/build_grammar.jai` compiles any generated grammar into its own archive for the machine it runs on, and writes a Jai file declaring it, with a `#library` line per platform:

```sh
jaic path/to/bindings/tree-sitter/tools/build_grammar.jai -interp -- name=toml url=<the grammar's .tar.gz> sha256=<its checksum>
jaic path/to/bindings/tree-sitter/tools/build_grammar.jai -interp -- name=toml source=path/to/tree-sitter-toml
```

```jai
#load "grammars/tree_sitter_toml.jai";      // written by the tool, beside grammars/<platform>/
toml, error := language_from_pointer(tree_sitter_toml());
tree := parse(toml, "a = 1");
```

It needs a C11 compiler (`cc`, or `cl` from a Visual Studio prompt) and nothing else. Run it on each platform you ship for, into the same `out=` folder. `language_from_pointer` checks the grammar's ABI version: 13 to 15 work with this runtime. A grammar whose external scanner is C++ (`scanner.cc`) isn't supported. On Windows, give an absolute `out=`: the tool can't see the folder it was started from there.

### Jai

There's no grammar for Jai built in. The most used one, [constantitus/tree-sitter-jai](https://github.com/constantitus/tree-sitter-jai) (MIT-0, ABI 15), says in its README that it isn't actively maintained any more, only merging pull requests, and its generated parser is 31 MB of C, 4.5 MB compiled: more than the other four together. It builds with the tool above, at commit `3f8ee75` (`sha256=88ff953bf0588e66ff26a3556e89c50d659b8b7f62a22de2cc8fb843dfd6b401` for GitHub's tarball of it), and parses Jai, though on this binding's `examples/hello.jai` it reports errors at `#string` blocks and at `tree:, error = ...`. The other Jai grammars on GitHub are smaller experiments, most without a license.

## API

Everything from `#import "tree-sitter"`. The doc comments in [module.jai](module.jai) have the details and examples, and `jacket doc` renders them. Types are named `Ts_*`, after tree-sitter's own `TS` prefix, so that generic names (`Ts_Tree`, `Ts_Node`, `Ts_Query`, `Ts_Range`) can't meet another library's.

| | |
|---|---|
| `language(.JSON)`, `language_from_pointer(p)` | A `Ts_Language`: bundled, or compiled separately. Static, never closed |
| `language_name`, `abi_version`, `kind_count`, `kind_name`, `kind_id`, `field_names` | What a grammar holds |
| `make_parser(language)`, `set_language`, `close(*parser)` | A `Ts_Parser`, reused across parses |
| `parse(*parser, source, old = null)`, `parse(language, source)`, `close(*tree)` | A `Ts_Tree`, keeping its own copy of the source as `tree.source` |
| `root_node(*tree)`, `to_sexp(*tree)` | The top node; the tree as tree-sitter prints it |
| `edit_text(source, start, old_end, new_text)` | The edited text and a `Ts_Input_Edit` describing the change, with bytes and points |
| `edit(*tree, change)`, then `parse(*parser, new_source, *tree)`, `changed_ranges(*old, *new)` | Incremental re-parsing, and what changed: `[] Ts_Range` |
| `kind`, `kind_id`, `is_named`, `is_missing`, `is_extra`, `is_error`, `has_error`, `is_null` | What a node is |
| `start_byte`, `end_byte`, `start_point`, `end_point`, `range`, `text`, `describe`, `to_sexp` | Where it is, and its text |
| `child`, `named_child`, `child_count`, `named_child_count`, `child_by_field`, `field_name_for_child`, `parent`, `next_sibling`, `prev_sibling`, `next_named_sibling`, `prev_named_sibling` | Moving around |
| `descendant_for_bytes`, `named_descendant_for_bytes`, `descendant_for_points` | The smallest node covering a span |
| `for children(node)`, `for named_children(node)`, `for walk(node)` | Children with `it_index`; every node below, as `.node`, `.depth` and `.field` |
| `make_tree_cursor(node)`, `goto_first_child`, `goto_next_sibling`, `goto_parent`, `current_node`, `current_field_name`, `current_depth` | A cursor, by hand |
| `compile_query(language, source, options)`, `close(*query)` | A `Ts_Query`, with `.capture_names` and `.pattern_count`. `Ts_Query_Options` limits its regular expressions |
| `for matches(*query, node)`, `for captures(*query, node)`, `capture(match, name)` | Matches (`.pattern`, `.captures`) or captures (`.node`, `.name`, `.index`, `.pattern`) |
| `point_at(source, byte)`, `error_text(error)`, `==` on points and ranges | |

Things worth knowing:

- **Errors** are a `Ts_Error` returned last: branch on `.kind` and print `error_text(error)`. Query errors say what and where, with `.offset` the byte in the query: `QUERY_NODE_TYPE: tree-sitter.compile_query: unknown node type `strin` at line 1, column 13 (offset 12)`. A syntax error in parsed source isn't an error of `parse`: it becomes `ERROR` and `MISSING` nodes, which `has_error` on the root finds.
- **Nodes borrow from their tree.** A `Ts_Node` records the address of the `Ts_Tree` it came from and that tree's serial number. It lasts until that tree is closed or replaced, or the variable holding it moves. Using it after that fails an assertion that says so, then answers as a null node: it never reads freed memory. So take nodes from the variable you'll keep the tree in, and after replacing a tree with a re-parsed one, take new nodes.
- **Points** count rows and columns from 0, and a column counts bytes, not characters: in `"é"`, the closing quote is at column 3.
- **Text.** `text(node)` is a view into the tree's copy of its source, valid as long as the tree. After `edit`, and until the re-parse, the edited tree's nodes no longer line up with that copy: `text(node, new_source)` reads from the text you have.
- **Predicates.** tree-sitter's C library leaves them to the caller, and this module evaluates `#eq?`, `#not-eq?`, `#match?`, `#not-match?` (with the `any-` forms for quantified captures), `#any-of?` and `#not-any-of?`. [Regular expressions](#regular-expressions) are RE2's. Directives ending in `!`, such as `#set!`, are accepted and change nothing. Any other predicate, `#is?` and `#is-not?` among them, makes `compile_query` fail with `.QUERY_PREDICATE` naming it, rather than be silently ignored.
- **Quantified captures.** Without anchors, `(argument_list (identifier)+ @a)` gives a match for each run of nodes as well as the longest, as tree-sitter does everywhere; in some grammars anonymous separators between the nodes split the runs.
- **Loops.** `for` over `children`, `walk`, `matches` and `captures` needs a plain `#import "tree-sitter"` (a local `using` works too). `break` and `continue` work. A match's `captures` slice lasts until the loop moves on; nodes last as their tree does. If a query loop can't run (a closed query, a null node), it runs no times and sets `query.error`, which every loop clears first.
- **The zero value fails clearly**: a zero `Ts_Parser`, `Ts_Tree`, `Ts_Query` or `Ts_Language` gives `.NOT_OPEN`, and a zero `Ts_Node` is a null node with empty answers. `close` is safe twice and on anything that failed.
- **Memory.** tree-sitter allocates its parsers, trees, cursors and queries with `malloc`, not `context.allocator`, and `close` frees them. A tree's copy of its source and a query's compiled predicates come from `context.allocator` when made. `to_sexp`, `edit_text`, `changed_ranges` and `field_names` return memory from `context.allocator`; names and kinds (`kind`, `capture.name`, `field`) are static or last as long as the query; `error_text`, `describe` and error messages are temporary.
- **Threads.** One parser per thread, and one thread at a time for a tree: tree-sitter says trees aren't thread-safe, and to give each thread a copy with `ts_tree_copy` (in the raw API). Separate parsers and trees may work on separate threads. A query too is for one thread at a time, as its loops set `query.error`.
- **Logging.** tree-sitter prints nothing unless asked, and this module never asks or logs.
- **Not wrapped**: parsing from a callback (`TSInput`), UTF-16 input, included ranges, parse progress callbacks and timeouts, lookahead iterators and Wasm grammars (the archive is built without Wasm). All but Wasm are in the raw API.

### Regular expressions

`#match?` and its relatives search a node's text with [libs/uniform](../../libs/uniform/README.md), whose syntax is RE2's. tree-sitter's CLI uses Rust's, which is nearly the same. Until version 0.27.2-1 of this binding so did this module, through Jacket's `Extensions/Regex`. What differs:

- **`\d`, `\w`, `\s` and `\b` are about ASCII only**, as they are in JavaScript, and so in web-tree-sitter. `^\w+$` no longer matches `é`, or `^\d+$` an Arabic digit. Write `[\pL\d_]` or `\p{Nd}` to mean those.
- **Refused now:** the `x` flag, a class within a class (`[a-z&&[^b]]`), long names of categories (`\p{Letter}`; write `\pL`), and one repetition after another (`a**`).
- **`[[a]` is a class of `[` and `a`**, where Rust refused it.
- **Errors** are `.QUERY_PREDICATE`. The offset is now that of the predicate itself, where it was that of the first one of its name in the query. The text of the reason is new, and says where in the expression it is.
- **Expressions are limited**, so that a query from someone else can't crash, fill memory or take long to compile: each to 10,000 instructions of `libs/uniform`, and all of a query's together to 100,000 and to 50 million steps of compiling, about 0.25 s at most. Over that, the error says which option to raise: `compile_query(language, source, .{ max_regex_instructions = 50_000, max_total_regex_instructions = 500_000, max_total_compile_steps = 500_000_000 })`. Of the 352 expressions below, the largest takes 5,553 instructions, a list of a few hundred words, and a whole file at most 11,861, and 1.9 million steps. A letter takes one instruction and `\pL` about 1,500. See [Patterns from someone else](../../libs/uniform/README.md#patterns-from-someone-else).
- **A query can still be slow on purpose.** A search takes at most the expression's instructions times the length of the node's text: at 10,000 instructions that's about 0.2 ms per byte, and a query can ask it of many nodes. Lower the limits if you run queries that you don't trust on long texts.
- **Speed:** one search takes a few hundred nanoseconds instead of about ten. In whole queries that hardly shows: 900,787 captures took 0.7 s before and after.

Checked on the 352 expressions in the `#match?` predicates of 178 query files, from 19 grammar repositories and the Helix and nvim-treesitter editors. Each was tried on 34,642 texts with both engines. The same 13, which use look-around or Vim's syntax, are refused by both. Four of the others gave another answer, for 28 of the 11.7 million pairs, all with `\d` or `\w` and a character beyond ASCII. The captures of 35 query files for ten languages, over their own source files, were the same.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `tree.handle` and `node.raw` pass straight to it, and the names are upstream's:

```jai
C :: #import "tree-sitter/c";
symbol := C.ts_node_grammar_symbol(node.raw);
```

**Changed after 0.27.2-1:** enum values of the raw module print a shorter name: `C.TSQuantifier.TSQuantifierZeroOrOne` prints `ZeroOrOne`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.

The bundled grammars are there as `C.tree_sitter_json()` and so on, and `C.ts_current_free` frees what api.h says to `free`.

### Using it at compile time

With `lib/linux-x64/libtree-sitter.so` in place, which comes with the published archive, compile-time code can parse and query: a metaprogram can `#run` over C headers or JSON while the program compiles, and the final program still links the static archive, with no shared library at run time. The `.so` holds the runtime and the JSON and C grammars, 850 KB; Python and Bash would make it over 2.5 MB, so in `#run` they fail with "not available here". Without the file, `#run` gives a clear error and can't silently load a system `libtree-sitter`, which may be another version. `tools/make_shared.jai` makes it for the host. Only linux-x64 has one. Nothing here calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and a source checkout of that time, and in CI on Ubuntu 22.04, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64 | Ran: all tests and examples in CI on Ubuntu 22.04, and locally under qemu, where the compile-time test skips itself, as there's no `.so` for arm64 |
| macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, with archives built there. The compile-time test skips itself |

The published archives were built and tested on each platform by the `publish-prebuilts` workflow: 2.7 to 2.9 MB, and 3.3 MB for Windows. The Linux ones were built on Ubuntu 22.04 and name no `__isoc23_*` symbols; the `.so` was linked with Zig for a glibc 2.28 floor.

## How it was checked

Nothing in `tests/` uses the network.

- **Upstream's corpora.** Each grammar repository's `test/corpus/*.txt` pairs source with the tree its authors expect, and `tree-sitter test` checks them. A selection is copied into `tests/corpus/` (196 cases: JSON's 6, C's expressions, statements and declarations, 60, Python's expressions and statements, 69, and Bash's commands and statements, 61), read and compared as the CLI does (its `crates/cli/src/test.rs`: the longest divider, comment lines, fields stripped when the expected tree has none). All pass. The reader is tested on its own, and the case counts are fixed, so a reader that skipped cases would fail.
- **Positions** in multi-line source with two- and three-byte UTF-8, against offsets counted by hand, for bytes, points, `descendant_for_points` and `point_at`.
- **Edits**: four edits to a JSON document whose changed ranges were worked out by hand (none for a token changing in place, the new array for `true` becoming `[null]`, the new element for an insertion, none for a deletion), each also checked against a fresh parse; and a multi-line edit whose points, shifted old nodes and changed range are known.
- **Queries**: captures in known C source, every predicate against counts made by hand, quantified captures with `#eq?` against `#any-eq?`, and every query error kind with its offset, including a predicate on line 3.
- **Broken input**: `MISSING` tokens in JSON and C, and `ERROR` nodes, with their positions.
- The zero value of every type, a second `close` of each, a node used after its tree was closed or replaced (the assertion fires, twice and once), `#run`, and the test framework's leak check on every test.

Linked with every other binding in this repository in one program, on linux-x64: it ran, with no clashing symbols. Besides the C API and the grammars' functions, the archive's global names all begin with `ts_`; the three that didn't (`range_intersects`, `range_within`, `_ts_dup`) are renamed at compile time.

## Maintainers

`tools/build_libs.jai` replaces upstream's Makefile and CMake: it downloads the runtime and each grammar from GitHub with pinned SHA-256s, compiles `lib/src/lib.c` and each grammar's `parser.c` and `scanner.c` with upstream's flags (C11, `_POSIX_C_SOURCE=200112L` and friends; `/std:c11` with MSVC), and archives them as separate members. It copies `api.h`, the grammar `parser.h`, the license texts and the test corpora into `vendor/` and `tests/corpus/`, and does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc`, `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio 2019 16.8 or later prompt (`cl`, `lib`) |

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/tree_sitter/api.h
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux, with zig
```

The generator keeps upstream's names, adds the bundled grammars' functions and `ts_current_free` (declared through a named type: Jacket 0.44.0 and 0.45.0 silently ignore `#elsewhere` after an inline procedure type), renames a parameter called `string`, and fails if `api.h` ever gains an `extern` global. To update a grammar, change its entry in `GRAMMARS` in `tools/build_libs.jai`, `GRAMMAR_NAMES` in the generator if adding one, `Ts_Grammar` and `language` in `module.jai`, and the corpus case counts in `tests/corpus.jai`.

## License

| Part | License |
|---|---|
| tree-sitter runtime | MIT, (c) 2018 Max Brunsfeld |
| ICU's UTF macros in the runtime (`lib/src/unicode/`) | ICU license, (c) Unicode, Inc. |
| tree-sitter-json | MIT, (c) 2014 Max Brunsfeld |
| tree-sitter-c | MIT, (c) 2014 Max Brunsfeld |
| tree-sitter-python | MIT, (c) 2016 Max Brunsfeld |
| tree-sitter-bash | MIT, (c) 2017 Max Brunsfeld |
| [libs/uniform](../../libs/uniform/README.md#license), for `#match?` | MIT, (c) 2020 Raphael Luba, and BSD-3-Clause, (c) 2009 The RE2 Authors, with notices by Lucent and Unicode, in its `licenses/` |

Each as its repository's `LICENSE` says; the texts are in [vendor/licenses/](vendor/licenses/), and cover the corpus files in `tests/corpus/` too. All are permissive. A program you distribute with this binding linked in should carry the notices of the runtime, of uniform and of the grammars it uses. A grammar you build with `tools/build_grammar.jai` keeps its own license.
