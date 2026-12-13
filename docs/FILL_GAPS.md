# Filling the gaps in build_new.jai to replace build.jai

## Current State

`build_new.jai` implements **step 3** of `BUILD_PLAN.md` (the build's core): `list`, `libs`, `examples`, `imports`, `test`, `rejections`. The components live in `/projects/jai-libs/jai-libs/build_new/` as separate `.jai` files. `build_new.jai` is the top-level driver that dispatches to them.

**What's missing:**

| Step | Gap | Evidence |
|---|---|---|
| 2 | Library modules users import (remove `Extensions/*` and Jacket-only names) | `tools/check_rejections.jai`, `tools/fetch.jai` exist separately; 25 `bindings/*/tools/fetch.jai` not removed |
| 4 | `generate` (bindings regeneration) | No `generate` command in `COMMANDS`; `Bindings_Generator` not wired |
| 5 | `testkit` as test API; switch 163 imports from `Extensions/Testing` | `libs/testkit/module.jai` still `#import "Extensions/Testing"` |
| 6 | Fixtures for audio-plugin/staffpad; rejections reader | `rejections` is two-step; fixtures not implemented; `jacket test` still runs in CI |
| 7 | Workflow & README migration | `_binding.yml` and audio-plugin workflows still use `jaic build.jai -interp --` |
| 8 | CI guard (refuse `-interp`, Jacket-only names, `Extensions/*`) | Not in `build_new.jai` |
| - | Building from source (`build_libs.jai`) | `build_new` refuses with "not in this build yet" |
| - | `integration` / `demo` combined programs | Refused |
| - | `force` rebuild | Refused |
| - | Package management (`tools/package.jai`) | Not wired |

---

## Gap 1: Building from source (step 3.5, build_libs.jai)

**What `build.jai` does (line 232):**
```jai
run_command("jaic tools/build_libs.jai -interp -- force", ...)
```

**How to do it in `build_new`:**
Compile `tools/build_libs.jai` in a workspace and run it as a program:

```jai
// In build_new/libraries.jai, when a library has source to build:
build_libs_program :: () -> Compile_Request {
    r: Compile_Request;
    r.label = "build_libs";
    r.files = .[from_anywhere("tools/build_libs.jai")];
    r.import_paths = .[from_anywhere("build_new/testing"), from_anywhere("tools")];
    r.name = "build_libs";
    r.may_write_nothing = false;
    return r;
}

// Then run it:
run_build_libs :: (l: Library, force: bool) -> outcome: Run_Outcome {
    program := compile(build_libs_program());
    if !program.ok fail("build_libs", "failed to compile");
    args: [..] string;
    array_add(*args, "force");  // if force
    outcome := run_command(program.path, args);
    return outcome;
}
```

**Supporting tools already exist:**
- `tools/build_common.jai` — `fetch_and_unpack`, `compile_c`, `archive_objects`, `check_needs_no_libgcc`
- `tools/fetch.jai` — the one fetch tool (replaces 25 per-binding scripts)
- The per-binding `bindings/*/tools/build_libs.jai` scripts stay, but they no longer call `jaic build.jai -interp` back for dependencies; `build_new` provides `needs` first.

**Key change:** `build_libs.jai` scripts call `run_command("jaic tools/build_libs.jai -interp -- force", ...)` for ggml/onnxruntime/llvm-faust. In `build_new`, those calls are removed; `build_new` orders `needs` and fetches them first.

---

## Gap 2: Generating bindings (step 4, generate command)

**What `build.jai` does (line 725):**
```jai
run_command("jaic tools/generate.jai -interp -- <library>", ...)
```

**How `generate.jai` works (from `~/jai/my_modules/blake3/generate.jai`):**
```jai
#import "Bindings_Generator";

Generate_Bindings_Options :: struct {
    library_search_paths:        [..] string;
    libraries:                   [..] Library;  // Library = {filename, identifier}
    include_paths:               [..] string;
    source_files:                [..] string;
    strip_prefixes:              [..] string;
    try_to_preserve_comments    := true;
    generate_library_declarations := false;
    add_generator_command       := true;
    footer                      := "";
    // ... more options
}

generate_bindings :: (opts: *Generate_Bindings_Options, output_filename: string) -> bool;

my_visitor :: (decl: *Declaration, parent_decl: *Declaration) -> Declaration_Visit_Result {
    if decl.kind == .MACRO_DEFINITION && ends_with(decl.name, "_H") {
        decl.decl_flags |= .OMIT_FROM_OUTPUT;
        return .STOP;
    }
    if array_find(DECLARATIONS_TO_OMIT, decl.name) {
        decl.decl_flags |= .OMIT_FROM_OUTPUT;
        return .STOP;
    }
    if array_find(TYPES_WITHOUT_TYPE_INFO, decl.name) {
        decl.decl_flags |= .TYPE_INFO_NONE;
    }
    return .RECURSE;
}
```

**How to wire it into `build_new`:**

1. **Add `generate` to `COMMANDS`:**
```jai
COMMANDS :: string.[
    // ... existing commands
    "generate",
];
```

2. **Compile `tools/generate.jai` for the library:**
```jai
generate_library :: (l: Library) -> outcome: Run_Outcome {
    program := compile(.{
        label = tprint("generate %", l.name);
        files = .[from_anywhere(tprint("%/tools/generate.jai", l.folder))];
        import_paths = .[from_anywhere("build_new/testing"), from_anywhere("tools/translate")];
        name = tprint("generate_%", l.name);
    });
    if !program.ok fail("generate", tprint("failed to compile %", l.name));
    outcome := run_command(program.path, .[l.name]);
    return outcome;
}
```

3. **Reference the committed module:**
```jai
// In bindings/<lib>/tools/generate.jai, the output is now `c/module.jai`:
output_filename := "c/module.jai";
```

4. **Post-process with the translator** (once `ci/translator` is ready):
```jai
// After generate.jai writes raw output:
Translate.write_generated_from("c/module.jai", raw);
```

**Key insight from `~/jai/modules/Bindings_Generator/module.jai`:**
- The `Bindings_Generator` module works in-process (no `jaic` subprocess needed)
- `generate_bindings` is a compile-time procedure called from `#run` or a compiled program
- The 27 `bindings/*/tools/generate.jai` scripts already take no arguments except `-install`
- They import `Bindings_Generator`, `File`, `File_Utilities`, `String` (some also `File_Utilities`)
- The `visitor` pattern handles declaration filtering (skip header guards, API macros, unknown types)

---

## Gap 3: testkit as test API (step 5)

**What `build.jai` does (line 704):**
```jai
run_command("jacket test <library>", ...)
```

**How `build_new/tests.jai` already works:**
- Discovers `@test` procedures in `tests/*.jai` (no `main`)
- Adds a `main` that runs the one named on the command line
- Runs each test in its own process with a temporary folder

**What's needed:**
1. **Grow `libs/testkit/module.jai` into the repo's test API:**
```jai
// libs/testkit/module.jai currently imports "Extensions/Testing"
// Replace with plain Jai:
Test :: struct {
    name: string;
    // ... expect, expect_equal, expect_close, skip, fail, cleanup, temp_dir
};

expect :: (expr: bool, msg: string = "") {
    if !expr fail(tprint("expected %: %", msg, expr));
}
expect_equal :: ($T: Type) (a: $T, b: $T, msg: string = "") {
    if a != b fail(tprint("expected %: % != %", msg, a, b));
}
// ... similar for expect_near, expect_null, require, etc.
```

2. **Switch 163 files from `#import "Extensions/Testing"` to `#import "testkit"`:**
```jai
// Before:
#import "Basic";
#import "Extensions/Testing";

// After:
#import "Basic";
#import "testkit";
```

3. **Keep the old `Extensions/Testing` import working** until all files are switched (or fail if it's used):
```jai
// In build_new, when compiling a library:
if uses_extensions_testing(program) {
    fail("testkit", "still uses Extensions/Testing");
}
```

**Key insight:** The 163 imports are mechanical. The `Extensions/Testing` module is in `~/jai/modules/Extensions/Testing/` (or in `build_new/testing/Extensions/Testing/`). Once `libs/testkit` replaces it, the build can refuse `Extensions/Testing` in any file it compiles.

---

## Gap 4: Fixtures for audio-plugin/staffpad (step 6)

**What `build.jai` does (lines 432, 714, 748, 784, 793 in audio-plugin tests):**
```jai
// In tests/features.jai:
run_command("jaic build.jai -import_dir libs -exe .build/gain.clap gain.jai", ...)
```

**How `build_new` should handle it:**
1. **Pre-build fixtures:** Before running audio-plugin tests, build all plugin scripts in workspaces:
```jai
// In build_new/tests.jai, when testing audio-plugin:
build_fixtures :: (l: Library) -> problem: string {
    fixture_scripts := .["lib/clap/build.jai", "lib/au/build.jai", "lib/vst3/build.jai", ...];
    for fixture_scripts {
        program := compile(.{
            label = tprint("fixture %", it);
            files = .[from_anywhere(tprint("%/%", l.folder, it))];
            import_paths = .[from_anywhere("build_new/testing"), from_anywhere("libs/audio-plugin/build")];
            name = tprint("fixture_%", it);
        });
        if !program.ok return tprint("fixture % failed", it);
        outcome := run_command(program.path, .["-install"]);
        if outcome.exit_code != 0 return tprint("fixture % failed to install", it);
    }
    return "";
}
```

2. **LV2 helper in a second workspace** (from `libs/audio-plugin/build/module.jai:285`):
```jai
// The build_module already builds plugins in a workspace. For the LV2 helper:
build_lv2_helper :: (l: Library) -> outcome: Run_Outcome {
    helper_program := compile(.{
        label = "build_vst3_validator";
        files = .[from_anywhere("bindings/vst3/tools/build_vst3_validator.jai")];
        import_paths = .[from_anywhere("build_new/testing")];
        name = "build_vst3_validator";
    });
    if !helper_program.ok fail("lv2_helper", "failed to compile");
    outcome := run_command(helper_program.path, .["-install"]);
    return outcome;
}
```

3. **Helper programs in tests** (clap:360, vst3:386):
```jai
// These are fixtures too: compile them before the tests run
build_helper :: (path: string) -> program: Program {
    return compile(.{
        label = tprint("helper %", path);
        files = .[from_anywhere(path)];
        import_paths = .[from_anywhere("build_new/testing")];
        name = "helper";
    });
}
```

**Key insight:** The fixtures are just programs that need to be built before the tests run. `build_new` already compiles programs; it just needs to do it once per library before running tests.

---

## Gap 5: Rejections reader (step 6, check_rejections.jai)

**What `build_new/rejections.jai` does:**
Builds each file, checks if it failed, and reports the compiler's message.

**What's needed:** A program that reads a `rejections` log and compares it with each file's first line:
```jai
// tools/check_rejections.jai (already exists in build_new/)
// Reads a log file and verifies each rejection has the expected message
check_rejections :: (log_path: string) -> outcome: Run_Outcome {
    log_text, ok := read_entire_file(log_path);
    if !ok fail("check_rejections", tprint("can't read %", log_path));
    
    // For each file in the log:
    //   - extract the file path
    //   - extract the expected message (first line of the .jai file)
    //   - extract the compiler's message from the log
    //   - compare (ignoring compiler-specific wording)
    //   - fail if they don't match
}
```

**Key insight:** The two-step process is `build_new - rejections <library>` → `.build/results/rejections-<library>.txt`, then `tools/check_rejections.jai .build/results/rejections-<library>.txt`. This is already in `build_new/rejections.jai` and `build_new/check_rejections.jai`.

---

## Gap 6: CI guard (step 8)

**What `build.jai` uses that the guard should refuse:**
- `-interp` flag
- `Jai_Lexer` module
- `Extensions/Environment`, `Extensions/Testing`, etc.
- `get_path_of_running_executable()`
- `jacket test`
- `jaic`/`jacket` subprocess calls

**How to implement:**
```jai
// In build_new, when compiling any program:
check_no_forbidden :: (program: Program) -> problem: string {
    for program.own_files {
        content, ok := read_entire_file(it);
        if !ok continue;
        if holds(content, "-interp") return "uses -interp";
        if holds(content, "#import \"Extensions/") return "uses Extensions/";
        if holds(content, "#import \"Jai_Lexer\"") return "uses Jai_Lexer";
        if holds(content, "get_path_of_running_executable") return "uses get_path_of_running_executable";
        if holds(content, "jaic") || holds(content, "jacket") return "uses jaic/jacket";
    }
    return "";
}
```

**Key insight:** The guard runs after every compile. If any file uses forbidden imports or names, the build fails with a clear message.

---

## Gap 7: Workflow & README migration (step 7)

**What `_binding.yml` currently does:**
```yaml
- name: Build
  run: |
    jaic build.jai -interp -- libs ${{ inputs.lib }}
    jaic build.jai -interp -- test ${{ inputs.lib }}
    jaic build.jai -interp -- examples ${{ inputs.lib }}
```

**What it should do:**
```yaml
- name: Build
  run: |
    jaic build.jai - libs ${{ inputs.lib }}
    jaic build.jai - test ${{ inputs.lib }}
    jaic build.jai - examples ${{ inputs.lib }}
```

**And check for the `DONE` line:**
```yaml
- name: Check results
  run: |
    if ! grep -q "DONE" .build/results/libs-${{ inputs.lib }}.txt; then
      echo "libs did not complete"
      exit 1
    fi
```

**Key insight:** The workflows just change `-interp --` to `-`, and add a `DONE` check. The result files are written by `build_new` to `.build/results/<command>-<library>.txt`.

---

## Gap 8: Package management (tools/package.jai)

**What `build.jai` does (line 140):**
```jai
run_command("jaic tools/package.jai -interp -- <library>", ...)
```

**How to do it in `build_new`:**
Compile `tools/package.jai` in a workspace and run it:
```jai
package_library :: (l: Library) -> outcome: Run_Outcome {
    program := compile(.{
        label = tprint("package %", l.name);
        files = .[from_anywhere("tools/package.jai")];
        import_paths = .[from_anywhere("build_new/testing")];
        name = "package";
    });
    if !program.ok fail("package", tprint("failed to compile %", l.name));
    outcome := run_command(program.path, .[l.name]);
    return outcome;
}
```

**Key insight:** `tools/package.jai` is already a compiled program (no `-interp` needed). Just compile it and run it.

---

## Gap 9: Integration/Demo programs (not in plan)

**What `build.jai` does (lines 905-908):**
```jai
run_command("jaic tests/integration/all_bindings.jai -import_dir bindings -exe ...", ...)
```

**How to do it in `build_new`:**
```jai
integration :: () -> outcome: Run_Outcome {
    program := compile(.{
        label = "integration";
        files = .[from_anywhere("tests/integration/all_bindings.jai")];
        import_paths = .[from_anywhere("bindings"), from_anywhere("libs"), from_anywhere("build_new/testing")];
        name = "all_bindings";
    });
    if !program.ok fail("integration", "failed to compile");
    outcome := run_command(program.path, .["-all"]);
    return outcome;
}
```

**Key insight:** This is just another program to compile and run. The `all_bindings.jai` file already exists; it just needs to be added to `COMMANDS`.

---

## Gap 10: Force rebuild (not in plan, but easy)

**What `build.jai` does (line 232):**
```jai
run_command("jaic tools/build_libs.jai -interp -- force", ...)
```

**How to do it in `build_new`:**
Pass `force` as an argument:
```jai
build_libs_program.force = wants_force();
```

**Key insight:** The `force` flag is already handled by `tools/build_libs.jai` scripts. Just pass it through.

---

## Migration Order

1. **Step 1: Prototype & probes** — ✅ Done (already in `build_new/`)
2. **Step 2: Library modules** — Remove `Extensions/*` from `libs/testkit/module.jai`, switch 163 imports, add CI guard
3. **Step 3: Build core** — ✅ Done (`list`, `libs`, `examples`, `imports`, `test`, `rejections`)
4. **Step 4: `generate`** — Wire `Bindings_Generator` into `build_new`, add `generate` command
5. **Step 5: `testkit`** — Grow `libs/testkit`, switch imports, keep `Extensions/Testing` as fallback
6. **Step 6: `test`** — Add fixtures for audio-plugin/staffpad, `rejections` reader
7. **Step 7: Workflows** — Update `_binding.yml` and audio-plugin workflows to use `jaic build.jai - ...`
8. **Step 8: CI guard** — Refuse `-interp`, `Extensions/*`, `Jai_Lexer`, `jaic`/`jacket`

Then:
- Add `build_libs`, `package`, `integration`, `demo`, `force` commands
- Remove per-binding `tools/fetch.jai` (25 files), `tools/generate.jai` (27 files), `tools/build_libs.jai` (24 files)
- Update `README.md` and library READMEs
- Delete `build.jai`

---

## Key APIs to Use

From `~/jai/modules/Compiler/module.jai` and `400_workspaces.jai`:
- `compiler_create_workspace(name)` → `Workspace`
- `get_build_options(w?)` → `*Build_Options`
- `set_build_options(*opts, w)` → void
- `compiler_begin_intercept(w)` → void
- `compiler_wait_for_message()` → `*Message`
- `compiler_end_intercept(w)` → void
- `add_build_file(path, w?)` → void
- `add_build_string(text, w?)` → void
- `Message.File`, `Message.Import`, `Message.Typechecked`, `Message.Complete`, `Message.Phase`

From `~/jai/modules/Bindings_Generator/module.jai`:
- `Generate_Bindings_Options` struct with all the options
- `generate_bindings(*opts, output_filename)` → `bool`
- `Declaration_Visitor` callback for filtering declarations
- `Declaration_Visit_Result` enum (`STOP`, `RECURSE`)

From `build_new/compile.jai`:
- `Compile_Request` struct (label, files, import_paths, name, etc.)
- `Program` struct (ok, path, used, loaded, tests, own_files)
- `compile(*r)` → `Program`
- `Found_Test` struct (name, place, takes_test, notes)
- `TEST_SUPPORT` string (adds `Jai_Libs_Testing` import)
- `test_main(tests)` → string (generates main procedure)

From `build_new/tests.jai`:
- `test_library(l)` → void
- `run_test(l, folder, what, program, t)` → void
- `next_folder()` → number, path, problem
- `STARTS_A_COMPILER` array (tests that can't run in `build_new`)

From `libs/audio-plugin/build/module.jai`:
- `build_plugin(b: Plugin_Build, loc?)` → `ok: bool`
- `Plugin_Build` struct (source, name, output_dir, bundle_id, etc.)
- Already builds in a workspace; just needs to be called from `build_new`

From `~/jai/my_modules/blake3/generate.jai` and `SQLite/generate.jai`:
- `Generate_Bindings_Options` with `strip_prefixes`, `visitor`, `footer`, etc.
- `my_visitor` pattern (skip header guards, API macros, unknown types)
- `generate_bindings(opts, output_filename)` → `bool`
- Post-processing (rename `unknown` to `unk` in SQLite)

---

## Verification

After filling each gap:
1. **Static check:** `build_new.jai` compiles (no syntax errors)
2. **Test one library:** `build_new - test blake3` (pure Jai, no C)
3. **Test one C library:** `build_new - test sqlite` (needs archive)
4. **Test one audio-plugin test:** `build_new - test audio-plugin` (needs fixtures)
5. **Test `generate`:** `build_new - generate blake3` (needs archive, libclang)
6. **Test `rejections`:** `build_new - rejections sqlite/orm` (235 files)
7. **Test `build_libs`:** `build_new - libs blake3` (builds from source)
8. **Test `package`:** `build_new - package blake3` (packages archive)
9. **Test `integration`:** `build_new - integration` (all bindings in one program)
10. **Test `force`:** `build_new - libs blake3 force` (rebuilds from source)
11. **Run CI workflow:** `build-new.yml` should pass for one library
12. **Delete `build.jai`** only after all 11 pass

---

## Risks

1. **Memory growth:** The official compiler may keep memory per workspace like Jacket. If so, one-library-per-run is the rule.
2. **`exit(0)` in `#run`:** If any program being compiled calls `exit(0)`, the whole build ends with exit code 0. The `DONE` line in result files prevents CI from missing this.
3. **`#run` step limit:** Jacket's 1,000,000,000 steps are shared by the metaprogram and all workspaces. The 78 programs used 11 million (1%). With one library per run, the budget is plenty.
4. **`delete_directory_tree` missing on official compiler:** The build uses our own `#foreign rmdir` instead.
5. **`@test` discovery:** The official compiler reports tests in a different order than Jacket. `build_new` sorts them.
6. **`Extensions/Testing` still in 163 files:** Until switched, the build can't refuse it. Use a `#import "testkit"` fallback that imports `Extensions/Testing` if `testkit` doesn't exist.
