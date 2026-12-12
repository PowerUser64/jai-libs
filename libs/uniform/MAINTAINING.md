# Maintaining uniform

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/uniform in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/uniform). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests. They need no RE2 |
| `python3 tools/check_marks.py` | Finds changes to upstream's files that have no mark. CI runs it |
| `tools/make_cases.py` | Writes `tests/data/cases.txt`, with RE2's answers. It says how to run it |
| `tools/classes_oracle.cc` | Writes `tests/data/classes.txt`. It says how to run it |

## Where things are

| Files | Whose |
|---|---|
| `module.jai`, which programs use | Ours |
| `upstream/search.jai`, what it needs from inside, and `upstream/budget.jai`, the limits | Ours |
| The rest of `upstream/` | uniform's, at commit `9059cd1`, with our changes. Its build, readme and tests are left out |

Each changed line has `jai-libs` on it, or is between `// jai-libs {` and `// jai-libs }`, with its number in the list below, if it has one. To see every change to upstream's files:

```sh
git diff $(git log --format=%h --diff-filter=A -- libs/uniform/upstream/nfa.jai) -- libs/uniform/upstream
```

**To update uniform:** put its new files into `upstream/` in a commit of their own, apply that diff, and run the tests.

## What we changed

Wrong at `9059cd1`, each with its test in `tests/fixes.jai` by this number, unless another file is named:

1. `make_rune_cache_key` shifted two bytes before widening them. The first lost all its bits, so classes of characters beyond ASCII could match others: `[\x{800}-\x{81f}\x{850}-\x{85f}]` matched U+0840. This is Jacket's reading of `cast(u64)lo << 9`. If the official compiler casts first, it never had this, and the parentheses change nothing there.
2. `^` searched in `x` failed an assertion, which ended the program.
3. Compiling took memory quadratic in the number of instructions, within the limit of 100,000: over 4 GB for `{{99}{1000}*` (tests/safety.jai).
4. Counts within counts weren't limited: `((a{100}){100}){100}`.
5. `\p{Greek}` was refused, and `\p{Greek` crashed. `\p` at the end of a pattern read past it.
6. `\p{any}` was the class of everything, rather than `\p{Any}`, and its negation would have matched: it began again after U+FFFF, in 16 bits. No pattern showed that, since 5 refused them all.
7. `[[:alpha:]]` was refused, and `[[:a` crashed.
8. `\x41` was refused, and so were `\a`, `\f`, `\v`, and `\0` at the end of a pattern. `\01` and `\x{` there read past it.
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
20. `a{1000}` repeated 37,000 times, `\pL` 87,000 times, or 20,000 groups took gigabytes, and so did deep nesting: `(?:b` 50,000 deep. `a{0,3}` repeated 16,666 times took 12 s. There are limits for all of these, in `upstream/budget.jai` (tests/safety.jai).
21. A compiled pattern kept all the memory that compiling took: 30 MB for a large one, 64 KB for the smallest (tests/safety.jai).

Not wrong, but changed: `remove_regexp` does nothing, since it searched a list as long as the pattern each time; the anchors at the start and end of a pattern are left out of the program, as in RE2; a search takes its memory from the stack rather than a new 64 KB block; and a search for whether there's a match stops at the first sign of one.

## How it was checked

| Compared with | How much | Result |
|---|---|---|
| RE2's exhaustive tests, as recorded in Go's repository. They aren't in this one | 107,012 patterns, 11,433,768 searches | All the same |
| RE2 itself (google-re2 1.1.20261208), with random patterns, many of them junk, over three or six texts each | 260,000 patterns, 1.1 million pairs | The same, groups included, but for 24 patterns: those over our smaller limit on size, such as `\pN{1000}`, and groups named with letters beyond ASCII |
| RE2's classes, over every Unicode character | 2,195 classes | The same, with the tables of RE2's Unicode version in place of ours. Ours are the same as RE2's at Unicode 13.0, entry by entry |
| `Extensions/Regex`, whose rules are Rust's | 95,720 replacements | All the same |

- **`jacket test`** compares 8,185 patterns and 383 classes with RE2's answers, recorded in `tests/data/`. It also has a test for each fix above, the worst patterns for memory and time, and 6,000 random ones.
- **The worst patterns** that we and an independent check found stay under 100 MB while they compile and search, and compile in at most 0.15 s, optimized. Of 940 more generated shapes, nested and repeated up to 100 KB, the worst took 68 MB and 94 ms.
- **Sizes:** of 352 expressions from syntax highlighting, nearly all take under 250 instructions. The largest, a list of words, takes 5,553 instructions and 880,000 steps of compiling. `^[\pL_][\pL\pN_]*$` takes 3,128 instructions, and 13 words about 15,000 steps. A step takes at most about 5 ns, the most of 3,143 generated patterns on an x64 desktop with `-o`.
- **How the limits grow:** memory while compiling is 16 MB, and 480 bytes for each of `max_instructions`. Steps are 10 million, and 400 for each. An instruction takes 8 bytes in a compiled pattern.
