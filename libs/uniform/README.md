# uniform

Regular expressions whose search time grows in step with the length of the text, never faster, whatever the pattern. With [limits](#patterns-from-someone-else), they're safe for patterns from people you don't trust. The engine is Raphael Luba's [uniform](https://github.com/rluba/uniform), a port to Jai of Google's [RE2](https://github.com/google/re2), with [21 fixes](MAINTAINING.md#what-we-changed). There's no look-around and no backreference, since no known way does those in such time.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT and BSD-3-Clause, with two more notices: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "uniform";

main :: () {
    date, error := compile_regex("(?P<year>\\d{4})-(\\d\\d)-(\\d\\d)");
    defer close(*date);
    if error.kind != .NONE { print("%\n", error_text(error)); exit(1); }

    text := "Released 2026-12-11, patched 2027-01-02.";
    for find_all(*date, text) print("% at %\n", it.text, it.start);

    rewritten := replace_all(*date, text, "$3/$2/${year}");
    defer free(rewritten);
    print("%\n", rewritten);   // Released 11/12/2026, patched 02/01/2027.
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=uniform&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `uniform/`, or put `uniform/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name uniform --module libs/uniform --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/uniform/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `compile_regex(pattern, options)`, `close(*re)` | Makes a `Uniform_Regex`, and frees it. Closing twice, or after an error, is safe |
| `matches(*re, text)`, `matches_whole(*re, text)` | Whether it matches anywhere, or the whole text |
| `find(*re, text, start = 0)` | The first match: `start`, `end`, `text`, and whether there is one |
| `find_groups(*re, text, start = 0)` | The first match and its groups, by number. A group that took no part has a `start` of -1 |
| `for find_all(*re, text)`, `next_match(*re, text, previous)` | Every match, as a loop or by hand |
| `replace(*re, text, replacement)`, `replace_all(...)` | The text with the first match, or all, replaced |
| `group_index(*re, name)`, `re.group_count`, `re.names` | Named groups |
| `escape_regex(text)` | A pattern that matches `text` itself |
| `error_text(error)` | One line, such as `SYNTAX at 5: unknown escape \1` |

| Options | Meaning |
|---|---|
| `case_insensitive`, `multi_line`, `dot_all`, `swap_greed` | The flags `i`, `m`, `s` and `U` |
| `max_instructions`, `max_compile_steps` | [Limits](#patterns-from-someone-else) |

In a replacement, `$1`, `${1}`, `$name` and `${name}` are groups, `$0` is the whole match, and `$$` is a dollar sign.

## The syntax

It's [RE2's](https://github.com/google/re2/wiki/Syntax):

| Part | What there is |
|---|---|
| Characters | `.`, which is any but a line break unless `dot_all` is set, `[a-z]`, `[^a-z]`, `\d \w \s \D \W \S`, `[[:alpha:]]` and the other POSIX names, `\pL`, `\p{Greek}`, `\P{Lu}`, `\p{^Lu}`, and `\C` for any byte |
| Escapes | `\n \t \r \a \f \v`, `\x41`, `\x{1F600}`, `\101`, `\Q...\E`, and a backslash before punctuation |
| Repetition | `* + ? {3} {3,} {3,5}`, and lazy with a `?` after. Up to 1000, counting those inside it |
| Groups | `(...)`, `(?:...)`, `(?P<name>...)`, `(?<name>...)`, `(?i) (?m) (?s) (?U)`, `(?i:...)`, `(?-i)` |
| Places | `^ $`, the ends of the text, or with `multi_line` of each line. `\A \z`, `\b \B` |

If you know Rust's regular expressions, or Jacket's `Extensions/Regex`, these differ:

- `\d`, `\w`, `\s` and `\b` are about ASCII, so `\w` doesn't match `é`. Write `\pL`, `\p{Nd}` or `[\pL\d_]` for more.
- There's no `x` flag and no `[a-z&&[^b]]`. `[[` is a class that has `[` in it.
- `a**` is an error.
- Categories have only their short names (`\p{Lu}`), and scripts theirs. `\p{Alphabetic}` is refused.
- The Unicode tables are version 13.0.

## Good to know

- **Errors** are returned. Nothing is printed or logged. Only an error's message is in temporary storage.
- **Which match:** the leftmost, and of those the one that the pattern prefers, as in Perl, RE2, Go and Rust. `find_all` and `replace_all` skip an empty match right after another match, and one inside a character.
- **Memory:** a pattern comes from `context.allocator`, and `close` frees it. What `find_groups`, `replace`, `replace_all` and `escape_regex` return is yours to free. A search uses the stack, or `context.allocator` for a large pattern, and leaves nothing behind.
- **Threads** can share a pattern, if they can use `context.allocator`.
- **Text** is read as UTF-8. Invalid bytes match only `\C`, and don't stop a search. As in RE2, `.` and classes such as `[^a]` also take some sequences that aren't valid: characters written with too many bytes, surrogates, and what's past U+10FFFF.

## Patterns from someone else

A pattern that you don't trust gives a result or an error, never a crash. Past any of these limits, the error is `TOO_LARGE`:

| Limit of | At most | What ordinary patterns take |
|---|---|---|
| The pattern | 256 KiB | |
| Parentheses within each other | 1000 | Under 10 |
| Instructions | 100,000, or `max_instructions` | Under 250. A letter takes 1, and `\pL` about 1,500 |
| Memory while compiling | 64 MB. Less with a smaller `max_instructions` | 64 KB |
| Steps of compiling, up to about 5 ns each | 50 million, or `max_compile_steps`. Fewer with a smaller `max_instructions` | 700 for a letter, and 330,000 for `\pL` |
| Groups times instructions | 4 million | |

- **A search can still be slow.** Its time grows with the instructions times the length of the text. The largest patterns take about 2 ms for each byte, and up to 10 ms with groups: half an hour or more for a megabyte. **If others choose the pattern and the text is long, lower `max_instructions`.** The time falls with it.
- **Many patterns together:** add up `re.instructions` and `re.compile_steps`, and give each pattern what's left as its `max_compile_steps`.
- **A compiled pattern** keeps about 1 KB, and the largest about 1 MB.

## Speed

Searching is 10 to 80 times slower than with Jacket's `Extensions/Regex`, and compiling takes about as long. That's fine for lines, words and file names, and slow for gigabytes. RE2 has faster engines, which this port hasn't. The figures are from one run on a busy x64 desktop, with `-o`:

| Job | uniform | Extensions/Regex |
|---|---:|---:|
| Compile `^[A-Z][A-Z\d_]*$` | 2 µs | 48 µs |
| Compile 30 words with `\|` between them | 32 µs | 13 µs |
| Compile `\pL+` | 460 µs | 670 µs |
| Compile one of 352 patterns from syntax highlighting, on average | 40 µs | 50 µs |
| Search a word for one of those, on average | 330 ns | 13 ns |
| Search 1 MB for `(?i)error`, which isn't there | 20 ms | 1.8 ms |
| Search 1 MB for `[^a-z]\w+$`, which isn't there | 100 ms | 1.2 ms |

## Examples

[hello](examples/hello.jai) finds, loops and replaces: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Testing

Over 11 million searches of RE2's own exhaustive tests gave the same answers, and so did a million random ones, but for patterns that are over the limits here and groups with names beyond ASCII. The tests in the repository compare 8,185 patterns with RE2's recorded answers. They and the example pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details.

## License

Most of the code is translated from RE2, and a translation keeps the license of what it's made from. **A program that you distribute must come with both of the first two notices,** for example in its documentation. The next two belong to parts of it, and by our reading should go along too.

| Part | License | File |
|---|---|---|
| uniform, (c) 2020 Raphael Luba | MIT | [uniform-LICENSE](licenses/uniform-LICENSE) |
| RE2, (c) 2009 The RE2 Authors | BSD-3-Clause | [RE2-LICENSE](licenses/RE2-LICENSE) |
| `upstream/rune.jai`, from Rob Pike's and Ken Thompson's UTF-8 library, (c) 2002 Lucent Technologies | Its own notice | [Lucent-NOTICE](licenses/Lucent-NOTICE) |
| The tables in `upstream/unicode_group.jai` and `upstream/unicode_casefold.jai`, from the Unicode Character Database | Unicode License | [Unicode-LICENSE.txt](licenses/Unicode-LICENSE.txt) |
| `module.jai`, `upstream/search.jai`, `upstream/budget.jai`, the tests and the tools, except RE2's patterns in `tests/data/cases.txt` (BSD-3-Clause) | MIT | The [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE) of this repository |
