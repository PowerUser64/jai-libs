# Maintaining tree-sitter

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/tree-sitter in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/tree-sitter). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` and `ar` on Linux, Xcode Command Line Tools on macOS, a prompt of Visual Studio 2019 16.8 or later on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/tree_sitter/api.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |

## How it's built

`tools/build_libs.jai` replaces upstream's Makefile and CMake. It downloads the runtime and each grammar from GitHub, checks their SHA-256, and compiles them with upstream's flags. Each grammar is its own member of the archive. It copies `api.h`, the grammars' `parser.h`, the license texts and the test files into `vendor/` and `tests/corpus/`.

- **Sizes:** the archives have 2.7 to 3.3 MB. A stripped program on linux-x64 that parses JSON has 540 KB, and one with all four grammars 2.9 MB.
- **The shared library** holds the runtime, JSON and C, in 850 KB. With Python and Bash it would have over 2.5 MB.
- **Linux:** the archives are built on Ubuntu 22.04 and name no `__isoc23_...` functions. The shared library needs glibc 2.28.
- **Names:** besides the C API and the grammars, all global names begin with `ts_`. The three that didn't (`range_intersects`, `range_within`, `_ts_dup`) are renamed when compiling.
- **The generator** keeps upstream's names, adds the grammars' functions and `ts_current_free`, renames a parameter called `string`, and fails if `api.h` ever gains an `extern` global. `ts_current_free` is declared through a named type, because Jacket 0.44.0 and 0.45.0 silently ignore `#elsewhere` after a procedure type that's written in place.

**To update a grammar,** change its entry in `GRAMMARS` in `tools/build_libs.jai`, and the counts in `tests/corpus.jai`. To add one, also change `GRAMMAR_NAMES` in the generator, and `Ts_Grammar` and `language` in `module.jai`.

## How it was checked

| What | How |
|---|---|
| The grammars' own test files | 196 cases (6 for JSON, 60 for C, 69 for Python, 61 for Bash), read and compared as tree-sitter's program does. Their number is fixed, so a reader that skips some fails |
| Positions | Source of several lines with characters of two and three bytes, against offsets counted by hand |
| Edits | Four edits to a JSON document whose changed ranges were worked out by hand, each also compared with a fresh parse, and an edit over several lines |
| Queries | Captures in known C, every predicate against counts made by hand, quantified captures, and every kind of error with its offset |
| Broken source | `MISSING` and `ERROR` nodes, and where they are |
| Misuse | Zero values, a second `close`, and nodes used after their tree was closed or replaced |

**Regular expressions:** 352 expressions in the `#match?` predicates of 178 query files, from 19 grammars and the editors Helix and nvim-treesitter, were each tried on 34,642 texts, with uniform and with Rust's rules.

- Both refuse the same 13, which use look-around or Vim's syntax.
- Four others gave another answer, for 28 of 11.7 million pairs, all with `\d` or `\w` and a character beyond ASCII.
- The captures of 35 query files for ten languages, over their own source files, were the same.
- One search takes a few hundred nanoseconds, where it took about ten. In whole queries that hardly shows: 900,787 captures took 0.7 s with either.
- The largest whole file of queries takes 1.9 million steps of compiling.

One program links this with every other binding in the repository, without clashes.
