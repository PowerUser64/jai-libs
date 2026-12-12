# translate

Turns Jai that Jacket accepts into Jai that the official compiler accepts too, so that one source works with both. It edits the text in place and keeps comments and layout. What it can't change, it reports.

**It runs on Jacket only, and it can't tell you that your code works on the official compiler.** It knows only the differences that somebody has seen there, and some of those [it can't find](#known-misses). Only a run on that compiler shows the rest.

## Quick start

From the root of a clone of [jai-libs](https://github.com/PowerUser64/jai-libs):

```sh
jaic build.jai -interp -- libs zstd                            # once: code is compiled to look at it, and needs its compiled part
jaic tools/translate/translate.jai - bindings/zstd             # show what would change, and what can't be changed
jaic tools/translate/translate.jai - -write bindings/zstd      # change the files
jaic tools/translate/translate.jai - -output ../out .          # write a translated copy, with a report for each library
```

**Commit your work before `-write`,** as it changes the files in place, and run your tests afterwards: the command doesn't compile its results. For modules that aren't in this repository, give `-import_dir` before the `-`.

> **Compiling a file runs its `#run`.** To ask the compiler about your code, the command compiles it, and that runs its compile-time code, with whatever that does. So **files can be written even without `-write`.** Use `-text_only` for code that you don't trust, and look at `git status` afterwards.

## Options

`translate.jai` lists all of them, and the exit codes.

| Option | What it does |
|---|---|
| `-write` | Changes the files |
| `-output <folder>` | Writes a translated copy of one folder into a new one, with a report in `official_compatibility.txt` |
| `-text_only` | Compiles nothing, and changes only what the text alone settles |
| `-quiet`, `-no_problems` | Prints less |
| `-some_values` | Prints the places that differ only for some values |
| `-report <file>` | Writes a report, whose lines `report.jai` describes |
| `-host_only` | Compiles only for this system. More is then undecided |
| `-large` | Allows more than 40 programs, without a limit on memory |

- **Relative paths** are from where you start the command. Only the variable `PWD` says where that was. Shells other than `cmd` and PowerShell set it. Without it, a relative path is refused: give the whole one.
- **Files are written whole or not at all.** With `-output`, the copy is made as `<folder>.translate-part`, and gets its name when it's complete. If a run fails, delete that folder yourself.
- **Only the files and folders that you name** are reported on, also if others are compiled with them.
- **`kept.txt`** lists files that are left alone on purpose, since they hold such forms to test them. One that no longer holds what its line says makes the exit code 1.

## Reading the result

| In a report | Means |
|---|---|
| `nothing_found` | No rule found a reason why the library wouldn't work. **It isn't proof that it works** |
| `nothing_found_in_text` | The same with `-text_only`, so less was looked at |
| `known_not_to_work` | Something is left that's known to be refused or missing there |
| `not_translated_yet` | All findings could be changed, and weren't, because the command only showed them |
| `unknown` | Something couldn't be compiled, read or understood, or a library that it imports wasn't in the same run |
| `failed` | A program that wasn't compiled, or failed to compile |
| `left_out` | What isn't looked at, with the known misses |
| **No report at all** | Take it for `unknown`, **whatever the exit code.** Some code can end the compiler itself |

**Programs that build other programs** (`#run,stallable`, or `compile_time_command_line`) aren't compiled, and are `failed`.

### What differs only for some values

Some code compiles on both, and gives another result for a NaN, an infinity or a few numbers: `if a == b`, `less := a < b`, `pow` of `float64`. There are hundreds of such places, and most never see such a value. The command only counts them, `-some_values` prints them, and a report has them as `values` lines.

**They change neither the exit code nor the verdict, so a clean result says nothing about NaN.** Read them for code that checks its input for NaN, or that compares with numbers worked out elsewhere.

## What the official compiler does with a NaN

In compiled code on Linux x64, with `x` a NaN. In `#run`, all of these are right. Entry 49 of [the list of differences](../../docs/OFFICIAL_JAI_COMPATIBILITY.md) has every form that was tried.

| Code | There |
|---|---|
| `x > 0` and the other ordered comparisons, alone as the condition of `if`, `while` or `ifx` | Right |
| The same as a value, beside `&&` or `\|\|`, or after `!` | **True.** `if x > 0 && yes` is taken, and `if !(x > 0)` isn't |
| `x == y`, alone as a condition | **True** |
| `x != y`, as a value | **False** |
| `x != x`, as a value | **False,** though `if x != x` is taken |
| `x == x`, alone as a condition | **True** |
| `x == x` as a value, after `!`, and in `x == x && x > 0` | Right, which is false. So **`!(x == x)` is a safe test for a NaN,** as a whole condition, as a value, and beside `&&` and `\|\|`, as far as it was asked. It only helps the number that it names |
| `x == y` beside `&&` or `\|\|` | Right, which is false |
| `x != y` beside `&&` or `\|\|` | **False,** though `if x != y` alone is taken |

The command writes `!(x == x)` for `x != x` where the compiler says that `x` is a float, and reports it elsewhere. It doesn't change the others. **A check that refuses a NaN, such as `if !(ratio > 0) return error;`, you have to find and rewrite by hand.** `x == x && x > 0` is right.

## Known misses

These are wrong on the official compiler, and no rule finds them. A report's `left_out` lines name some of them. **There are more:** the rules know what was seen up to round 12 of trials on that compiler, and of round 12 only five forms. Most entries of [the list of differences](../../docs/OFFICIAL_JAI_COMPATIBILITY.md) from number 89 on have no rule, so read those too.

| What | Seen in |
|---|---|
| An integer that isn't a constant and a number in one `ifx`, as `ifx a < b then a else size` with an s64 and an s32 | Nobody has seen what it does there |
| `#assert type_of(X)` or `#run f(type_of(X))` in inserted text, after `X := #insert ...` in the same text: "used before its declaration" | sqlite's ORM: entry 93 of that list |
| An `enum` or `enum_flags` without a type has 8 bytes there, and 4 on Jacket. Write the type | uniform, and a small program for it |
| Text: where `formatFloat` rounds a number that's exactly between two | audio-plugin |
| A name that your module shares with a standard one there, other than `Complex`. We can't see which names that compiler's modules have | dsp beside `Math` |
| Linking: an archive that needs something of the C compiler's runtime library, such as `__popcountdi2` | blake3 and box2d |
| Something in how tests read C data with `#elsewhere`, which stopped that compiler with an internal error. The cause isn't known | sodium |

These are also different there, and have no rule:

- **`#insert,scope(call) "name"` as an expression** needs a semicolon in the text: `"name;"`.
- **A module that's reached by name and by `#import,file`** is two modules, with two sets of types.
- **What `#run` prints before `exit`** can be lost.
- **Code in strings** (`#insert` of text, templates, `add_build_string`) isn't looked at.

**Expect more.** Every time that new code was tried on the official compiler, it showed a difference that nobody had thought of.

## Memory and time

Compiling takes 100 to 300 MB for each program and system, which isn't given back before the end.

| Run | Memory | Time |
|---|---|---|
| One library | 0.3 to 7.6 GB. sqlite 8 GB, with some programs left out | 0.2 to 50 s, and up to 2 minutes on a busy computer |
| Every library, each in a process of its own | 8 GB at most | 5 to 15 minutes |
| `-text_only` over the whole repository | 0.3 GB | 8 to 25 s |

- **More than 40 programs** are refused without `-large`. So name a library or two at a time, and of sqlite one folder. audio-plugin has more than 40: name its folders one by one, or only what users import.
- **On Linux,** the command stops compiling when it has taken 6 GB. What's left is listed as `failed`, and counts as unknown.
- **On macOS and Windows there's no such limit, and neither with `-large`.** sqlite with all its tests took 23 GB.
- **"execution budget exhausted"** can end a run over a very large library, as Jacket limits the steps of compile-time code. `jaic -run_budget 0 tools/translate/translate.jai - ...` lifts that limit.

## In a program

```jai,ignore
Translate :: #import,dir "../../../tools/translate";
t := Translate.translate_text(text, "c/module.jai");   // t.text, t.changes, t.problems

// For a generator. The committed file is written only if all of it could be translated.
// Otherwise this exits with 1.
raw := Translate.raw_output();                         // .build/generated.jai
if !generate_bindings(o, raw) exit(1);
Translate.write_generated_from("c/module.jai", raw);
```

## Testing

Most test files are compiled before and after translating, and must give the same answers on Jacket. Those with code for other systems are compiled for three. To add a rule, see [MAINTAINING.md](MAINTAINING.md), which also says how it works.

## License

The [MIT License](../../LICENSE), as the rest of this repository's own code.
