# Maintaining translate

For people who add rules or change the translator. To use it, see [README.md](README.md). `cd tools/translate && jacket test` runs the tests, which take 9 GB and 30 s.

**Where the evidence comes from:** nobody here can run the official compiler. What it accepts is known from reports on small programs ("probes", in `tests/official/`), and from round 6 also on whole libraries, that a beta user's agent runs there. "Round 7, question ifx_literals" in a comment means such a program and its result.

## How it works

1. **Files** (`command.jai`): the `.jai` files of the folders named, without links, folders starting with `.`, `target`, and the `jacket` submodule.
2. **Programs** (`programs_of`): what to compile. First each file is translated from its text alone (`wanted_facts`). Only if the compiler could change the answer is a
   program that contains the file compiled. That's every file with code in it, since only the types show how numbers meet. A module of declarations is compiled only if its text leaves a question that the compiler can answer, or to learn which systems load a library. Files in `compile_fail` folders and programs that build others never are. A file that others `#load` goes with them, all test files of a `tests/` folder are one program, as `jacket test` has it,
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
| `forms.jai` | the rules of rounds 10 to 12 that the text settles |
| `values.jai` | the rules of rounds 10 to 12 about the types and values of numbers: what is noted as a program is compiled, and what the rule says |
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
| A node's `type` can point to memory that can't be read, and reading it ends the run | never read a type without `look` in `facts.jai`, which copies it through a pipe. On Windows it can't do that |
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
   is compiled before and after, translated twice, and tried with CRLF. One whose text contains `OS ` is compiled for three systems, and the others for this one. Names with `_by_text` aren't compiled.
9. **Mutations.** Break the rule in each way that matters (off, each condition gone, the fact ignored) and see a test fail. First check that the tests pass without a mutation where you run them.
10. **Run it over the repository** and read every change. The test in `identity.jai` then keeps the repository free of what the text alone can translate.
11. If tokens settle it, add it to `.github/official-forms/check.jai` too. That is a separate reader on purpose: the two check each other.

## Approaches that were dropped

- **Printing the program from the compiler's nodes** loses comments and layout.
- **`Jai_Lexer` from Jacket's library** for the tokens: in 0.45.0 it takes `\e` and `\%` in strings for errors and prints them, ends a note such as `@default('a b')` at the space, and has no names
  with letters outside ASCII. `lexing.jai` still compares the two on files it can read. That found a mistake in how exponents were read.
- **Compiling everything with `dead_code_elimination = .NONE`** checks whole imported modules, and generated ones hold constants that don't compile when someone looks (`S32_MAX` without `Math`).
- **Compiling modules of declarations too**: they need no facts, and take time and memory.
- **Setting a failed workspace back to OK**: refused by the compiler.
- **Long `switch` blocks for layout checks**, as the official generator writes: one line a struct and one helper check the same.

## Evidence without a rule

Each rule's comment in `rules.jai` has the evidence for its difference. Also shown, with no rule:

| What | Evidence |
| --- | --- |
| What it does with a NaN, as README.md has it | Linux x64. Round 8, probes `nan_*`, round 9, probes `nan_condition_*`, and round 11 |
| `#insert,scope(call) "name"` as an expression: "Semicolon expected after expression" | Round 6. With a semicolon it works: round 7, probes `insert_scope_call_semicolon` and `insert_scope_exists_semicolon`. The ORM builds such code in strings |
| A module reached by name and by `#import,file` is two modules | Round 6, question same_module_twice |
| What `#run` prints before `exit` can be lost | Round 6, probes `exit_*` |

The known misses are from round 9 (the shared name, linking, and the internal error in sodium's tests, which five small programs like it didn't show in round 12, probes `library_data_*`), round 11 (`formatFloat`), round 12 (inserted text) and round 13 (enums without a type, probe `enum_sizes`). Nobody has looked for rules in what rounds 13 and later showed, and of round 12 only five forms have one.

**Passed there, so they need no rule** (round 7): slash imports such as `#import "library/c"`, `\%` in a format string, `(cast(*Type) *info).*`, and `#import "Extensions/Testing"` when a module of ours has that name.

**Whole libraries that passed there:** in round 8 sherpa-onnx, midi and blake3, and in round 9 whisper, llama, opus, taglib, font, lv2, clap and ebur128, with what could be tested there. ebur128 failed one test of NaN in round 8. That was the code in those rounds' kits, which isn't the same as here.

## Notes on running it

- Running it over `libs/audio-plugin` left a `moduleinfo.json` in `tools/translate`, because a plugin's `#run` writes one in the working folder.
- A program that fails on this system isn't compiled for the others. Compiling two libraries that read files in a `#run` behind an `#if` for another system ended Jacket 0.45.0 itself.
- One process over the whole repository before its first conversion took 31 GB.
- `tools/official_status` names only what users import of audio-plugin, which takes 3.7 GB.
- soxr's check that refuses a NaN failed there because of `if !(ratio > 0)`.
