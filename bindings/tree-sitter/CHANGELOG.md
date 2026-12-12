# Changes to tree-sitter

Only what can break a program, newest first. Versions are those of the packages.

## 0.27.2-2

`#match?` and its relatives use [uniform](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/uniform), whose expressions are RE2's. Before, they used Jacket's `Extensions/Regex`, whose expressions are Rust's.

- **`\d`, `\w`, `\s` and `\b` are about ASCII only.** `^\w+$` no longer matches `é`, or `^\d+$` an Arabic digit. Write `[\pL\d_]` or `\p{Nd}` to mean those.
- **Refused now:** the `x` flag, a class within a class (`[a-z&&[^b]]`), long names of categories (`\p{Letter}`: write `\pL`), and one repetition after another (`a**`).
- **`[[a]` is a class of `[` and `a`.** It was refused before.
- **Expressions have limits.** Over one, the error says which option to raise.
- **Errors** are `.QUERY_PREDICATE`, and their offset is that of the predicate. It was that of the first one with its name.

In the raw C API, enum values print a shorter name: `C.TSQuantifier.TSQuantifierZeroOrOne` prints `ZeroOrOne`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.
