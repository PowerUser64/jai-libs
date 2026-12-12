# One raw module per binding, on both compilers

Status: decided on 2026-12-12, after round 9, and not as this page proposed. A binding imports its raw module by name if the import path holds it, and by file otherwise. On the
official compiler that's one module for the library and the program, and importing a binding by its folder keeps working too: questions `raw_find_passes_type`,
`raw_find_by_folder` and `raw_find_by_folder_passes_type`, and blake3's and ggml's tests, all pass there. By name alone, as proposed below, importing by folder fails there as it does on Jacket
(`raw_name_by_folder`). `raw.jai` in each binding does it: see "The raw module" in
[MAKING_BINDINGS.md](MAKING_BINDINGS.md). It has changed in two ways that haven't run on the official compiler: it goes by name only if the module found is the binding's own, byte for byte, and
the choice is a constant rather than `#if #run`. What follows is the proposal as it was.

## The problem

Every binding imports its generated C declarations by file, and tells users to import them by name:

```jai
C :: #import,file "c/module.jai";    // in bindings/zstd/module.jai
C :: #import "zstd/c";               // in a user's program
```

On Jacket these are one module, so `c.handle` passes to `C.ZSTD_CCtx_getParameter`. On the official compiler they are two, with two sets of types, and the
call is a type error (round 6, question `same_module_twice`). Of 126 programs in this repository, 19 pass a raw type across this way. They include the ORM's own code.

## What the official compiler accepts

Round 7, linux-x64. Each question is a module of a few lines, and each passed:

| Form | In the library | In the program | Question |
| --- | --- | --- | --- |
| Public name | `C` by file, and again `Zstd_C :: #import,file "c/module.jai";` | `Zstd_C.f(...)` | `raw_module_imported_again` |
| Alias | `C` by file, and `Zstd_C :: C;` | `Zstd_C.f(...)` | `raw_module_alias` |
| By name | `C :: #import "zstd/c";` | `C :: #import "zstd/c";` | `raw_module_by_name` |

The public name has also run in real libraries: sherpa-onnx, ebur128 and blake3 pass their raw-API tests with it (round 8). The other two have only run as those small questions.

## Proposal: the library imports its raw module by name

One line changes in each of the 28 bindings, and it stays private:

```jai
#scope_module
C :: #import "zstd/c";
#scope_export
```

Users keep what they write today, on both compilers:

```jai
#import "zstd";
C :: #import "zstd/c";
```

`Vst3 :: C;` and `Lv2 :: C;` stay. `Sherpa_C`, `Ebur128_C` and `Blake3_C`, which no release and no commit on trunk has, would go before `ci/sherpa-official` is merged, so that there's one way.

### What breaks, and for whom

| Who | By name | Public name |
| --- | --- | --- |
| Uses `-import_dir`, `import-path` or a `modules` folder beside the main file, as the README and the packages say | Nothing | Nothing on Jacket |
| Imports a binding by folder, `#import,dir "deps/zstd"`, with no import path that holds it | **Stops compiling, on Jacket too:** "module `zstd/c` not found". Adding the import path fixes it | Nothing |
| Renamed a binding's folder | **Stops compiling**, the same way | Nothing |
| Passes a handle to `#import "zstd/c"`, on the official compiler | Works, with the code as it is | **Still a type error** until they change to `Zstd_C` |
| The 19 programs here, and the ORM | No change | Each has to change |
| Learns the library | Nothing new | One more public name for each binding |

llama, whisper, sqlite/orm and sqlite/vector already import other modules of this repository by name, so they need an import path today.

### What was tried on Jacket

Jacket 0.45.0, linux-x64, type checks only. To see what the official compiler sees, a second copy of each `c` folder was put first on the import path, so `zstd/c` by name was a
different file from the library's own.

| Program | Library imports by file, two copies | Library imports by name, two copies |
| --- | --- | --- |
| zstd's tests | type error on `*ZSTD_CCtx_s` | no error |
| blake3's `tests/api.jai` | type error on `*hasher` | no error |
| ggml's `examples/hello.jai` | type error on `*ggml_backend` | no error |
| sqlite's `orm.jai` example | type error on `*sqlite3` | no error |

With one copy, all four type-check either way. blake3 was also imported from a `modules` folder beside the main file (works either way) and by folder path (the failure in the table above).

This shows that nothing in those programs reaches the raw module by another path. It doesn't show what the official compiler does: for that there is only the question `raw_module_by_name`.
The other 15 programs, Windows and macOS haven't been tried.

## Before applying it everywhere

1. Try it in a round with real libraries: blake3 (small, and known to pass with the public name), then ggml and sqlite with the ORM's example.
2. If it fails there, use the public name. It's the form with evidence from real libraries.
3. Otherwise change the 28 lines, `docs/MAKING_BINDINGS.md` ("Layout of the raw API"), and the README, which should say that an import path is required.
4. Add a test that fails on `#import,file "c/module.jai"` in a binding's `module.jai`: Jacket can't see the difference, so nothing else would notice.
