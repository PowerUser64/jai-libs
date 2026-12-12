# translate

Turns Jai that Jacket accepts into Jai that the official compiler accepts too, by editing the source text in place. Comments and layout stay. The result is meant to
compile on Jacket too and do the same there, so that there's one source for both compilers. The fixtures are compiled before and after to check that, and so was what has been
translated in this repository. The command doesn't compile its results: run the tests of what you translate.

It runs on Jacket only. Nobody here can run the official compiler. What it accepts is known from reports: small programs ("probes", and from round 6 whole
libraries) that a beta user's agent runs there. "Round 7, question ifx_literals" in a comment means such a program and its result.

```sh
jaic tools/translate/translate.jai - bindings/zstd             # show what would change and what can't be
jaic tools/translate/translate.jai - -write bindings/zstd      # write it
jaic tools/translate/translate.jai - -output ../out .          # a whole translated copy, with a report per library
cd tools/translate && jacket test                              # its tests
```

A relative path is taken from where you start the command. The compiler runs the program in `tools/translate`, so only the variable `PWD` says where that was. Shells other than
`cmd` and PowerShell set it. Where it's missing or can't be right, a relative path is refused: give the whole one.

Files are written whole or not at all. With `-output`, the copy is made as `<folder>.translate-part` and gets its name when it's complete. If a run fails, delete that folder yourself.

The probes in `tests/official/` hold rejected forms on purpose. `kept.txt` lists them, with the rules that would change each, and they're left as they are. One that no longer holds
what its line says makes the exit code 1.

`translate.jai` lists the options and exit codes. `report.jai` describes the report's lines.

In a program:

```jai
Translate :: #import,dir "../../../tools/translate";
t := Translate.translate_text(text, "c/module.jai");         // t.text, t.changes, t.problems

// For a generator. The committed file is only written when all of it could be translated; otherwise this exits with 1.
raw := Translate.raw_output();                               // .build/generated.jai
if !generate_bindings(o, raw) exit(1);
Translate.write_generated_from("c/module.jai", raw);         // or write_generated("c/module.jai", text)
```

## What differs only for some values

Some forms compile on both, and give another result for a NaN, an infinity or a few numbers: `if a == b`, `less := a < b`, Math's `pow` of float64s. There are hundreds, and most never see such a value. So they're
of a kind of their own, `SOME_VALUES`: the command says how many there are, `-some_values` prints them, and the report has them as `values` lines. They change neither the exit code nor what the report says
of a library. Read them for code that checks its input for NaN, or compares with numbers worked out elsewhere.

## Compiling a file runs its `#run`

To ask the compiler, the command compiles your programs and modules without output. That runs their compile-time code, with whatever that does. Running it over
`libs/audio-plugin` left a `moduleinfo.json` in `tools/translate`, because a plugin's `#run` writes one in the working folder. So without `-write` the command itself
writes nothing, but code it compiles may. Use `-text_only` for code you don't trust, and look at `git status` afterwards.

A program that fails on this system isn't compiled for the others. Such a library is `unknown` in the report. Besides the missing facts, there's another reason: compiling two libraries that read files
in a `#run` behind an `#if` for another system ended Jacket 0.45.0 itself. Then there's no report at all, so a script has to take a missing report for `unknown`, whatever the exit code.

Programs that build other programs (`#run,stallable`, or `compile_time_command_line`) aren't compiled, since they would do their work, or call `exit` and end the
translator. They're listed as `failed` in the report.

## How it works

1. **Files** (`command.jai`): the `.jai` files of the folders named, without links, folders starting with `.`, `target`, and the `jacket` submodule.
2. **Programs** (`programs_of`): what to compile. First each file is translated from its text alone (`wanted_facts`). Only if the compiler could change the answer is a
   program that contains the file compiled. A file that others `#load` goes with them, all test files of a `tests/` folder are one program, as `jacket test` has it,
   and a module with `#module_parameters` is compiled by importing it.
3. **Facts** (`facts.jai`): each program is compiled as a workspace for Linux x64, Windows x64 and macOS arm64. The typechecked messages are walked, and what the
   rules need is stored in tables by file and place.
4. **Tokens** (`syntax.jai`): the text as tokens with byte ranges, and the matching bracket of each bracket.
5. **Rules** (`rules.jai`): one walk over the tokens, keeping a stack of what each `{` opened (procedure, struct, `#if`, literal, `#code`) and which systems the code
   can be compiled for. At each token the rules for it run. They add edits (byte ranges and new text), changes (for people) and problems.
6. **Edits** (`module.jai`, `apply_edits`): sorted, checked not to overlap, and applied. With none, the original memory comes back.

| File | Holds |
| --- | --- |
| `module.jai` | the API, `Problem_Kind`, applying edits |
| `syntax.jai` | the tokens, and small questions about a text (what it loads and imports) |
| `rules.jai` | the walk and most rules. The comment on each member of the enum `Rule` has its evidence, also for the rules in the next two files |
| `forms.jai` | the rules of rounds 10 and 11 that the text settles |
| `values.jai` | the rules of rounds 10 and 11 about the types and values of numbers: what is noted as a program is compiled, and what the rule says |
| `facts.jai` | asking the compiler |
| `command.jai`, `report.jai`, `translate.jai` | the command, its report, and the program that starts it |
| `tests/` | `translation.jai` runs the files in `fixtures/`; `identity.jai` and `lexing.jai` run over the repository; `command.jai` runs the command; `compile_fail/` checks the layout helper |

### Matching facts to text

A fact's key is the line and column where the node starts. Columns are **bytes, from 1**, in the compiler's nodes and in `Token`, so they're equal, also after `é`.
The node starts at:

- a `return`: the word itself. With a backtick, the compiler's place is the `r`, one byte after the token's.
- a call: the whole expression, so `B` in `B.New(...)`. `expression_start` walks back to it.
- an `ifx`: the word, not the parenthesis around it. A cast: the word `cast`.

### What the compiler tells, and what it doesn't (Jacket 0.45.0)

Exact enough to edit by: bodies of procedures that nothing calls, of macros, of procedures inside procedures and structs, the branches of `#if` that are compiled, and the
types in a concrete body.

| Missing or wrong | What we do |
| --- | --- |
| Nothing for a `#if` branch that isn't taken | compile for three systems; elsewhere use the text if it settles the question, else report `UNDECIDED` |
| Nothing for `#assert`, `#run`, `#load`, `#import` outside a procedure | those rules use tokens |
| `#assert(a, "b")` and `#assert a "b"` give the same node | tokens |
| A call's `resolved_procedure_expression` is the **first overload**, whichever is called, in concrete code too | how many values a call returns comes from `procedure_expression.type`, which is right. Whose `New` is called is believed only if the program has no procedure of that name |
| `B.New(...)` through a named import has no resolved procedure | `whose_procedure` looks for the file's only `B :: #import "Basic";` |
| An integer where a float is wanted gets the float's type on its node | its declaration has its own. `nature_of` works out what an expression is by itself |
| A polymorphic procedure's own body has no types, or guesses; its instances are right, but they're only the ones this program makes | everything from a polymorphic body or struct is marked unknown, and stays so |
| Code in strings (`#insert` of text, templates, `add_build_string`) | not looked at. `left_out` in the report says so |
| A module imported by another is checked only where it's used | each file is compiled as part of a program of its own |
| A library (`m :: #system_library "m";`) is a declaration of a PLACEHOLDER | enough to say for which systems it was compiled, under a condition such as `#if WIN` |
| A program that fails to compile gives what was checked before the error, perhaps nothing | listed as `failed`; the rules fall back on the text |
| What holds for one system may not for another: `Word` can be a `u32` on one of them | facts count only where a program with the file compiled for every system that the code is for (`facts_are_complete`). Otherwise, and with `-host_only`, it's `UNDECIDED` |
| A failed workspace makes the whole compile exit with 1, and can't be reset | accepted: the command finishes its work first |

### The names of new variables

`return f();` becomes `count, ok := f(); return count, ok;`, with the names of the results. But a `defer`, a macro, inserted text or the body of a loop may read a variable of such a name
afterwards, and would then get the new one. Where the procedure has any of those, or the compiler couldn't say, the variables are called `forwarded_count` and so on. If the file has such a name
already, the place is reported and stays.

## Adding a rule

The `ifx` rule (`IFX_LITERALS`) as the example. `return ifx yes then 2 else 0;` in a procedure that returns `u8` compiles on Jacket and not on the official compiler.

1. **Evidence.** Find the probe or library run that shows the official compiler's answer, and one that shows the replacement works on both. Use only the generated
   sections of a report, never its notes. No evidence, no edit: such a form is reported as `UNPROBED`, or left alone. Here: "Number signedness mismatch. Type wanted: u8; type
   given: s64." (round 7, question ifx_literals), and `(ifx m.detach then cast(u32) 2 else 0)` in midi's `ump.jai`, which passes there (round 8).
2. **Name it** in the enum `Rule`, with a comment: before, after, evidence, and whether it uses tokens or the compiler, and why.
3. **Tokens or facts?** Use tokens if the text alone settles it. Here it doesn't: the same `ifx` in a place that wants an `s64` is fine. And whether `lower` in `ifx c then lower else 0`
   is a constant is for the compiler to say. So `facts.jai` notes the type of each `ifx` between constants (`note_node`, table `ifxes`), and `ifx_type` reads it.
4. **The undecided case.** Without facts for a place, report `UNDECIDED`. That also makes `wanted_facts` ask for the program to be compiled. A rule that stays silent without
   facts makes `nothing_found` untrue. If the text gives no reason to report a place, but the compiler might, set `asks_compiler` instead: then the program is compiled and nothing is said. That has a price in memory
   and time, so only where something could come of it.
5. **The edit.** Change as little as possible: insert `cast(u8) ` before the value, so comments around it survive. Edits may nest but not overlap. Think of what stands around it: here, an
   `ifx` that has a cast already, one inside another, the right side of a shift, and `1 << 9`, which needs parentheses for its cast.
6. **Call it** from `apply_rules`, in the `case` for its token.
7. **The counter-check.** Run the rule over code that has compiled and passed there. What it says about that code is wrong. It took the first form of INTEGER_CONSTANT and of EXPANSION_BY_VALUE away: blake3, clap,
   lv2, font and opus give a constant without a type for other integers in dozens of places, and ebur128 has a `for_expansion` by value, and all of them pass.
8. **Fixtures.** Add `fixtures/<name>.txt`: the text before, a line `---- after ----`, the text after. Mark what is reported with `// problem: <kind> <rule>` on its line. Put in what must stay
   untouched, with the same form in a string and a comment. Add an `#assert #run check()` that gives the same answer before and after. Then add the name to `FIXTURES` in `translation.jai`. Each fixture
   is compiled for three systems before and after, translated twice, and tried with CRLF. Names with `_by_text` aren't compiled.
9. **Mutations.** Break the rule in each way that matters (off, each condition gone, the fact ignored) and see a test fail. First check that the tests pass without a mutation where you run them.
10. **Run it over the repository** and read every change. The test in `identity.jai` then keeps the repository free of what the text alone can translate.
11. If tokens settle it, add it to `.github/official-forms/check.jai` too. That is a separate reader on purpose: the two check each other.

## Approaches that were dropped

- **Printing the program from the compiler's nodes** loses comments and layout.
- **`Jai_Lexer` from Jacket's library** for the tokens: in 0.45.0 it takes `\e` and `\%` in strings for errors and prints them, ends a note such as `@default('a b')` at the space, and has no names
  with letters outside ASCII. `lexing.jai` still compares the two on files it can read. That found a mistake in how exponents were read.
- **Compiling everything with `dead_code_elimination = .NONE`** checks whole imported modules, and generated ones hold constants that don't compile when someone looks (`S32_MAX` without `Math`).
- **Compiling every file**: most files need no facts. Asking only where it matters took a run over the repository from many minutes to about one.
- **Setting a failed workspace back to OK**: refused by the compiler.
- **Long `switch` blocks for layout checks**, as the official generator writes: one line a struct and one helper check the same.

## Memory and time

A workspace takes 100 to 300 MB, which isn't given back before the process ends, and each program is compiled three times. One process over the whole repository before its first
conversion took 31 GB. So the command refuses more than 40 programs without `-large`. On Linux it also stops compiling once it has taken 6 GB, what users import first: the programs that are left are
listed as `failed`, and count as not known. **On macOS and Windows there's no such bound**: there it only counts programs. With `-large` there's no such bound, and sqlite with all its tests took 23 GB.

| Run | Memory | Time |
| --- | --- | --- |
| one library | 0.3 to 6.5 GB, sqlite 8 GB, with some programs left out | 0.2 to 50 s |
| every library, one process each, one after another | 8 GB at most | 5 to 15 minutes |
| `-text_only` over the repository | 0.3 GB | 8 to 25 s |
| the tests | 8 GB | 30 s |

All code but modules of declarations is compiled now, since only the types show how numbers meet. Name a library or two at a time, and of sqlite one folder. audio-plugin has more than 40 programs: name its folders one by one, or only what users import (3.7 GB), as `tools/official_status` does. The report's `with_uses` needs the libraries that a library imports in the same run, and says `unknown` without them.

## What the official compiler does differently

Each rule's comment in `rules.jai` has the evidence for its difference. Also shown, with no rule here:

- **NaN, in compiled code** (linux-x64; round 8, probes `nan_*`, and round 9, probes `nan_condition_*`). With `x` a NaN:

  | | |
  | --- | --- |
  | `x == y` alone as a condition (round 11) | true: `if x == y` is taken |
  | `x != y` as a value (round 11) | false |
  | `x != x` | false as a value, though `if x != x` is taken |
  | `x == x` | false however it's used, so `!(x == x)` is right |
  | `x > 0` and the other ordered ones, alone as the condition of `if`, `while` or `ifx` | right |
  | the same as a value, beside `&&` or `\|\|`, or after `!` | comes out true: `if x > 0 && yes` is taken, `if !(x > 0)` isn't |

  In `#run` all of them are right. The rule `NAN_COMPARISON` writes `!(x == x)` for `x != x`, also beside `&&` and after `!`, where the compiler says that `x` is a float. Elsewhere, as in a polymorphic procedure, it's reported. The others aren't changed, and are `SOME_VALUES`: most never see a NaN. A check that refuses
  one, as `if !(ratio > 0) return error;`, has to be found among them and written differently by hand: soxr's fails there for that reason. `x == x && x > 0` is right, so what stands after such a guard isn't listed.
- `#insert,scope(call) "name"` as an expression, without a semicolon in the text: "Semicolon expected after expression" (round 6). With one, `"name;"`, it works (round 7, probes `insert_scope_call_semicolon` and
  `insert_scope_exists_semicolon`). The ORM builds such code in strings.
- A module reached by name and by `#import,file` is two modules, with two sets of types (round 6, question same_module_twice).
- What `#run` prints before `exit` can be lost (round 6, probes `exit_*`).

Whole libraries that passed there in round 8: sherpa-onnx, midi and blake3. ebur128 failed one test, of NaN, for the reason above. In round 9 whisper, llama, opus, taglib, font, lv2, clap and ebur128 passed, with what could be tested there. That was the code in the round's kits, which isn't the same as
on this branch: none of these libraries has been run there as it is here.

Passed there, so they need no rule (round 7): slash imports such as `#import "library/c"`, `\%` in a format string, `(cast(*Type) *info).*`, and `#import "Extensions/Testing"` when a module of ours
has that name.

In a report, `not_translated_yet` is a library whose only findings are edits that weren't written, because the command only showed them. A file that can't be read, or isn't read as Jai, makes its library
`unknown`. `nothing_found` means that no rule found a reason why a library wouldn't work.
**It isn't proof that it works**: only a run on the official compiler is. The report and the command say so too.

## Known misses

These are wrong there, and no rule finds them. Each `left_out` line of a report names one.

- An integer that isn't a constant and a number in one `ifx`, as `ifx a < b then a else size` with an s64 and an s32. Nobody has seen what it does there.
- `#assert type_of(X)` or `#run f(type_of(X))` in inserted text, after `X := #insert ...` in the same text: "used before its declaration" (round 12, sqlite/orm).
- An `enum_flags` without a type, which may have another size there (inferred from round 12; round 13 asks).
- Text: where `formatFloat` rounds a number exactly between two (round 11, audio-plugin).
- A name that one of our modules shares with a standard one there, other than `Complex` (round 9, dsp beside Math). We can't see which names that compiler's modules have.
- Linking: an archive that needs something from the C compiler's runtime library, as `__popcountdi2` in blake3 and box2d (round 9).
- An `ifx` between two C procedures, which stops that compiler with an internal error (round 9, sodium).

A rule exists only for what somebody has seen. Every round so far has shown a difference that nobody had thought of.
