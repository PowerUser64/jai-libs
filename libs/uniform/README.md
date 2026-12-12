# uniform

Regular expressions in pure Jai, in time linear in the text, whatever the pattern. The engine is Raphael Luba's
[uniform](https://github.com/rluba/uniform), a partial port of Google's [RE2](https://github.com/google/re2) to Jai, at commit
`9059cd1`, with the fixes [below](#what-we-changed). It's written for the official Jai compiler, and works with Jacket too.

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

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

From this folder: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`, and `jacket test`.

## Getting it into a project

1. Copy this folder, `libs/uniform/`, into `modules/` beside your program. It needs nothing else.
2. Or point the compiler at the repository: `jaic main.jai -import_dir path/to/jai-libs/libs`.
3. Or with Jacket: `jacket dep add <this repository> --name uniform --module libs/uniform`, then `jacket run`.

## The API

| Procedure | What |
|---|---|
| `compile_regex(pattern, options)` | A `Uniform_Regex` and a `Uniform_Error`. `options`: `case_insensitive`, `multi_line`, `dot_all`, `swap_greed`, `max_instructions` |
| `close(*re)` | Frees it. Safe twice, and after an error |
| `matches(*re, text)`, `matches_whole(*re, text)` | Whether it matches anywhere, or the whole text |
| `find(*re, text, start = 0)` | The first match: `.start`, `.end`, `.text`, and whether there is one |
| `find_groups(*re, text, start = 0)` | The first match and its groups, by number. A group that took no part has a `start` of -1 |
| `for find_all(*re, text)`, `next_match(*re, text, previous)` | Every match, as a loop or by hand |
| `replace(*re, text, replacement)`, `replace_all(...)` | The text with the first match or all of them replaced. `$1`, `${1}`, `$name`, `${name}`, `$0` for the whole match, and `$$` |
| `group_index(*re, name)`, `re.group_count`, `re.names` | Named groups |
| `escape_regex(text)` | A pattern that matches `text` itself |
| `error_text(error)` | One line: `SYNTAX at 5: unknown escape \1` |

- **Errors** are returned. Nothing is printed or logged.
- **Which match.** The leftmost, and of those the one that the pattern prefers, as in Perl, RE2, Go and Rust. `find_all` and `replace_all`
  skip an empty match right after another match, and one inside a character.
- **Memory.** A pattern comes from `context.allocator` when it's compiled, and `close` gives it back. A search uses the stack, or
  `context.allocator` for a large pattern, and gives it back before it returns. What `find_groups`, `replace`, `replace_all` and
  `escape_regex` return is yours to free. Only an error's message is in temporary storage.
- **Threads.** A search doesn't change the pattern, so threads can share one, provided `context.allocator` can be used from them.
- **Text** is bytes, read as UTF-8. Bytes that aren't valid UTF-8 match nothing but `\C`, and don't stop a search.

## The syntax

It's [RE2's](https://github.com/google/re2/wiki/Syntax). There's no look-around and no backreference: no known way does those in linear time.

| | |
|---|---|
| Characters | `.` (not a line break, unless `dot_all`), `[a-z]`, `[^a-z]`, `\d \w \s \D \W \S`, `[[:alpha:]]` and the other POSIX names, `\pL`, `\p{Greek}`, `\P{Lu}`, `\p{^Lu}`, `\C` for any byte |
| Escapes | `\n \t \r \a \f \v`, `\x41`, `\x{1F600}`, `\101`, `\Q...\E`, and a backslash before any punctuation |
| Repetition | `* + ? {3} {3,} {3,5}`, lazy with a `?` after. Up to 1000, counting those inside it |
| Groups | `(...)`, `(?:...)`, `(?P<name>...)`, `(?<name>...)`, `(?i) (?m) (?s) (?U)`, `(?i:...)`, `(?-i)` |
| Places | `^ $`, the start and end of the text, or with `multi_line` of each line; `\A \z`, `\b \B` |

Where it differs from Rust's regular expressions, and so from Jacket's `Extensions/Regex`:

- `\d`, `\w`, `\s` and `\b` are about ASCII: `\w` is `[0-9A-Za-z_]`, and doesn't match `é`. Write `\pL`, `\p{Nd}` or `[\pL\d_]` for more.
- No `x` flag (spaces and comments in a pattern), and no `[a-z&&[^b]]`. `[[` isn't a class within a class, but `[` within one.
- `a**` is an error.
- Only the short names of the general categories (`\p{Lu}`, not `\p{Uppercase_Letter}`), and the scripts. Not `\p{Alphabetic}` or `\p{Greek}`'s extensions.
- The Unicode tables are version 13.0.

## Patterns from someone else

A pattern can come from a file or a person you don't trust. It gives a result or an error, never a crash, and what it can take is bounded:

- A pattern is at most 256 KiB, and compiles to at most 100,000 instructions (or `max_instructions`). Past a limit, the error is `TOO_LARGE`.
- In the tests, the worst patterns found hold under 200 MB while they compile and search.
- A search takes at most the number of instructions times the length of the text. That's linear in the text, but the largest patterns are slow:
  with 100,000 instructions all in use, 10 to 30 ms per byte, which is hours for a megabyte. If others choose the pattern and the text is long,
  lower `max_instructions`: the time falls with it.

## Speed

The engine follows every way through the pattern at once, one byte at a time. RE2 does that only when its faster engines can't be used, and this
port has none of those. Against Jacket's `Extensions/Regex`, which has such engines, on an x64 desktop with `-o`:

| | uniform | Extensions/Regex |
|---|---|---|
| Compile `^[A-Z][A-Z\d_]*$` | 2 µs | 48 µs |
| Compile an alternation of 30 words | 32 µs | 13 µs |
| Compile `\pL+` | 460 µs | 670 µs |
| Compile each of 352 patterns from highlight queries, on average | 40 µs | 50 µs |
| Search one word, the same 352 patterns, on average | 330 ns | 13 ns |
| Search 1 MB for `(?i)error`, not found | 20 ms | 1.8 ms |
| Search 1 MB for `[^a-z]\w+$`, not found | 100 ms | 1.2 ms |

So compiling costs about the same, and searching is 10 to 80 times slower, less for an anchored pattern that fails at once. These are from one run on a busy machine, so take them roughly. That's fine for lines, words and file names, and slow for searching gigabytes.

## What we changed

`upstream/` holds uniform's files, each change marked `jai-libs`. Its own build, readme, tests and their submodule are left out. `module.jai`
is ours, and so is `upstream/search.jai`, the little it needs from inside. To see every change to upstream's files:

```sh
git diff $(git log --format=%h --diff-filter=A -- libs/uniform/upstream/nfa.jai) -- libs/uniform/upstream
```

Wrong at `9059cd1`, each with its test in [tests/fixes.jai](tests/fixes.jai) by this number, unless another file is named:

1. `make_rune_cache_key` shifted two bytes before widening them. The first lost all its bits, so classes of characters beyond ASCII could match others: `[\x{800}-\x{81f}\x{850}-\x{85f}]`
   matched U+0840. This is Jacket's reading of `cast(u64)lo << 9`. If the official compiler casts first, it never had this, and the parentheses change nothing there.
2. `^` searched in `x` failed an assertion, which ended the program.
3. Compiling took memory quadratic in the number of instructions, within the limit of 100,000: over 4 GB for `{{99}{1000}*` (tests/safety.jai).
4. Counts within counts weren't limited: `((a{100}){100}){100}`.
5. `\p{Greek}` was refused, and `\p{Greek` crashed.
6. `\P{Any}` matched.
7. `[[:alpha:]]` was refused, and `[[:a` crashed.
8. `\x41` was refused, and so were `\a`, `\f`, `\v`, and `\0` at the end of a pattern. `\01` there read past it.
9. `\Q...\E` didn't end at `\E`.
10. `a{-1}` crashed, and `a{ 2}` was a count.
11. `a**` was accepted, after which `**` in the middle of a pattern could mean anything.
12. `(?i)[@-A]` didn't match `a`.
13. `(?:|a)*` took the `a` first. RE2 fixed this after the port was made.
14. `(?:ab)(?:cd)(?i)1234` crashed, writing to memory it didn't have.
15. `a{1000}` repeated 33 times overflowed 16 bits.
16. A group that took no part in a match, and an empty match at the end, had no usable position.
17. `(?<name>...)` was refused. RE2 took only `(?P<name>...)` then.
18. A bad pattern was logged with `log_error`, and its memory was never freed. `compile` returns a `Status` now (tests/api.jai).
19. Compiling used the caller's temporary storage, and `uninit` freed with whatever allocator was current (tests/api.jai).
20. `a{1000}` repeated 37,000 times, `\pL` 87,000 times, or 20,000 groups took gigabytes: limits for those (tests/safety.jai).

Not wrong, but changed: `remove_regexp` does nothing, since it searched a list as long as the pattern each time; the anchors at the start and end of
a pattern are left out of the program, as in RE2; a search takes its memory from the stack rather than a new 64 KB block; and a search
for whether there's a match stops at the first sign of one.

**To update it:** put the new files in `upstream/` in a commit of their own, apply the diff above, and run the tests.

## How it was checked

- **RE2's exhaustive tests**, as recorded in Go's repository: 107,012 patterns and 11,433,768 searches, all the same. They aren't in this repository.
- **RE2 itself** (google-re2 1.1.20261208): 250,000 random patterns over three texts each: 90,000 well-formed ones, and 160,000 of junk, of which RE2 refuses most. The
  answers are the same, groups included, but for 43 patterns: those over our smaller limit on size, such as `\pN{1000}`, and groups named with letters beyond ASCII. 2,195 classes over every
  Unicode character, all the same, with the tables of RE2's Unicode version in place of ours. Ours are the same as RE2's at Unicode 13.0, entry by entry.
- **`Extensions/Regex`**, whose rules are Rust's: 95,720 replacements, all the same.
- **In this repository**, `jacket test` compares 5,685 patterns and 383 classes with RE2's answers, recorded in `tests/data/`, and needs no RE2.
  It also has a test for each fix above, the patterns that were worst for memory and time, and 6,000 random ones.

## Maintainers

`tools/make_cases.py` writes `tests/data/cases.txt`, and `tools/classes_oracle.cc` writes `tests/data/classes.txt`. Each says how to run it.

## License

MIT, (c) 2020 Raphael Luba, as [uniform's own license](licenses/uniform-LICENSE) says. But most of it is translated from RE2, and a translation keeps
the license of what it's made from, so RE2's holds too: [BSD-3-Clause, (c) 2009 The RE2 Authors](licenses/RE2-LICENSE). Both are permissive. A program
built with this has to carry both notices, in its documentation for example. Two parts have notices of their own: `upstream/rune.jai` comes from
the UTF-8 library of Rob Pike and Ken Thompson, [(c) 2002 Lucent Technologies](licenses/Lucent-NOTICE), and the tables in
`upstream/unicode_group.jai` and `upstream/unicode_casefold.jai` come from the Unicode Character Database, under the
[Unicode License](licenses/Unicode-LICENSE.txt). The patterns of RE2's search tests in `tests/data/cases.txt` are RE2's. `module.jai`,
`upstream/search.jai`, the tests and the tools are under this repository's MIT License.
