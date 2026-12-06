# Making the bindings feel native

The goal: give users an experience as close as possible to what they'd get if each project had been written in Jai.

**Tags.** **[V]** means I ran it, on Linux x64 with release v0.44.0, and on the checkout toolchain where noted. **[R]** means I read it in the code or docs and didn't run it. **[J]** is my judgment. Nothing here ran on macOS or Windows. Experiments are in `/projects/jai-bindings/.scratch/native-feel/`, indexed in the [appendix](#appendix-experiments). No binding was changed.

## Summary

The bindings are already good. Strings, slices, overloads and `defer` work nearly everywhere, and the differences from native Jai are concentrated in a few places:

| # | Finding | Evidence | Fix cost |
|---|---|---|---|
| 1 | **`#run` can use these libraries.** With a shared build beside the static archive, compile-time code calls the `.so`, and the final program still links the `.a`. BLAKE3 hashed a file during compilation, SQLite answered queries, and SoLoud rendered speech. | [V] on both toolchains | Small, not breaking |
| 2 | **Removing `,no_dll` alone is a trap.** With no `.so` beside the archive, `#run` silently loads the *system* library of that name. | [V] with `strace`: `/usr/lib/libsqlite3.so.0` | Avoided by the `link.jai` pattern below |
| 3 | **Wrappers crash when the allocator changes.** `open_media(path,, pool)` followed by `close_media(*media)` aborts in the default allocator. | [V] `ffmpeg/ffmpeg/module.jai:308` | Small, not breaking |
| 4 | **Some cleanup calls aren't safe twice.** A second SoLoud `destroy` segfaults, and a second LLVM `dispose` crashes. BLAKE3's zero-value `Hasher` silently gives a wrong digest. | [V] | Small, mildly breaking |
| 5 | **`C` and `Resampler` resolve by import order, with no error.** All seven bindings export `C`, and two export `Resampler`. Otherwise plain imports work well, apart from one ambiguity: `version()`. | [V] | Small, breaking |
| 6 | **Callbacks lose the caller's context.** SQLite functions don't see the caller's logger, allocator or `#add_context` fields. It can be fixed with `sqlite3_set_clientdata`. | [V] prototype | Medium, not breaking |
| 7 | **Returned data ignores `context.allocator`.** `query_all` made 0 allocations under a counting allocator. | [V] | Medium, breaking: 16 of 49 sqlite tests then report leaks, and nothing else fails |
| 8 | **`jacket doc` fails on sqlite and ffmpeg, and no doc comment is tested.** No module has a fenced example. One added to a copy ran as a test with no other change. | [V] | Small to medium, not breaking |

Routing `context.allocator` into the C libraries is **not** worth doing as a default. It's possible only for SQLite, and only process-wide.

## 1. Audit

### Scores

Scores are out of 5 against the stdlib's `Extensions/*` modules, the closest thing to native libraries. They're my judgment [J], based on the evidence below. `-` means the dimension doesn't apply.

| Dimension | blake3 | sqlite | ffmpeg | sherpa-onnx | llvm-faust | faust | soloud |
|---|---|---|---|---|---|---|---|
| Naming | 4 | 4 | 3 | 4 | 3 | 4 | 4 |
| Allocators, ownership | 5 | 3 | 2 | 3 | 3 | 4 | 3 |
| Errors | - | 4 | 3 | 2 | 3 | 3 | 4 |
| Logs, callback context | - | 2 | 3 | 1 | 1 | 3 | - |
| Printing | 3 | 4 | 3 | 3 | 1 | 3 | 4 |
| Strings, slices, hidden C | 5 | 5 | 2 | 4 | 2 | 4 | 4 |
| `for`, `using`, overloads | 3 | 5 | 4 | 3 | 2 | 3 | 5 |
| Cleanup | 5 | 3 | 2 | 5 | 1 | 3 | 2 |
| Docs and tools | 3 | 2 | 1 | 3 | 3 | 3 | 3 |
| Compile-time use today | 1 | 1 | 1 | 1 | 1 | 1 | 1 |

Metrics behind the scores [V]:

| | Public procs | With a doc comment | `s32`/`u32` in signatures | `AV*` or `C.` in signatures | Fenced examples |
|---|---|---|---|---|---|
| blake3 | 18 | 9 | 0 | 0 | 0 |
| sqlite | 67 | 53 | 0 | 0 | 0 |
| ffmpeg | 74 | 43 | 16 | 33 | 0 |
| sherpa-onnx | 86 | 36 | 18 | 5 | 0 |
| llvm-faust | 110 | 23 | 4 | 1, plus aliases | 0 |
| faust | 57 | 40 | 0 | 2 | 0 |
| soloud | 203 | 46 | 52 | 0 | 0 |

### What native looks like

These patterns come from reading the stdlib [R]:

- **Errors:** `Csv_Error`, `Json_Error`, `Archive_Error`, `Tls_Error` and `Time_Error` are each a struct with a `kind` from a `*_Error_Kind` enum, where `.NONE` means success, plus a `message`. `Pg_Error`, `Tls_Error` and `Client_Error` have `error_text(error)`, which gives one line in temporary storage. Simple cases return `bool` (`file_open`) or a `string` (`Csv_Source.fill`). No module shares an error type with another.
- **Allocation:** data comes from `context.allocator`, and the caller chooses `,, temp` (`csv_next(*reader,, temp)`, `md5()`, `format_uuid`). Text for display is temporary (`tprint`, `error_text`).
- **Stored allocators:** `Hash_Table.deinit` uses the allocator the table was built with (`Hash_Table/tests/hash-free.jai:19`).
- **Zero values work:** `Hash_Table.init` is deprecated: "Not needed: a zero-initialized Table is ready to use."
- **Cleanup words:** across Basic, File, Socket, Thread, Process, Hash_Table and Extensions, a rough `grep` of top-level names found about 129 with `free`, 60 with `close`, 30 with `release`, 15 with `deinit`, 11 with `destroy` and 1 with `dispose` [V]. `Audio_Stream` has `open(*r, path)` and `close(*r)`, Postgres has `connect` and `close`, Process has `create_process` and `deinit`, and Postgres has `free_result`.
- **Printing:** "Basic prints a struct member by member, with no hook for a type of its own" (`Extensions/Variant/module.jai:216`). The one hook is `context.print_style.struct_printer`, and it's opt-in (`use_variant_printing()`).
- **Stdlib bindings aren't the bar.** `xxHash`, `stb_image` and `lz4` keep raw C names. Native feel means `Extensions`, not these. raylib-jai also keeps C names, though its `PushMode3D` scope macros are a good idea.

### Naming

- **Good:** procedures are `snake_case` and types are `Capitalized_Snake`, matching the stdlib. `Faust_Dsp`, `Sqlite_Error`, `Media_File` (`ffmpeg/ffmpeg/module.jai:259`) and `Video_Settings` (`:872`) all read as Jai.
- **Bad, C names in public:** `AVFrame`, `AVRational`, `AVPixelFormat` and 8 more (`ffmpeg/ffmpeg/module.jai:19-29`), `av_q2d`, `av_err2str` and `AVERROR_*` (`:62-113`), and the `.AVCOL_RANGE_JPEG` members (`:609`).
- **Bad, unstripped enum members:** LLVM users write `.CodeGenLevelDefault`, `.RelocPIC` and `.ReturnStatusAction` (`llvm-faust/llvm-faust/module.jai:488-489`).
- **Inconsistent prefixes:** `Db`, `Stmt` and `Voice` have no prefix, while `Sqlite_Error`, `Soloud_Code` and `Faust_Dsp` do. ffmpeg mixes `close_media` and `media_metadata` with `Scaler`. LLVM mixes `build_add` with `jit_lookup` and `module_function`.
- **Colliding meanings:** `finalize` frees a statement in sqlite (`sqlite/sqlite/module.jai:175`) and produces a digest in blake3 (`blake3/blake3/module.jai:94`).
- **`get_` prefixes:** `get_volume` and `get_loop_point` in soloud are fine. The stdlib mixes both styles.

### Allocators

Wrappers can honor `context.allocator`. The libraries, mostly, can't [V unless marked]:

| Library | Does a hook exist? | Result | Wise as a default? |
|---|---|---|---|
| blake3 | Not needed: it doesn't allocate | - | - |
| sqlite | `sqlite3_config(CONFIG_MALLOC)` | Routed all of it through a Jai allocator: 6,192 allocations balanced to 0 live after `C.shutdown()`. After SQLite has started it returns `MISUSE` | **No.** It's process-wide and must be set before first use. The allocator must be thread-safe and outlive every connection. `,, temp` would corrupt it. Fine as an opt-in `use_allocator(a)` for arenas and leak tracing [J] |
| ffmpeg | No runtime hook in `c.jai`, only `av_max_alloc`. `configure` has a `--malloc-prefix` build option [R, from memory] | Not tried | No. It would need replacing the archive's allocator |
| sherpa-onnx | No allocator in the C API (`grep` found none), and the runtime's symbols are hidden in the archive [R] | - | No |
| faust | `setCMemoryManager` (`faust/faust/c.jai:271`) | 0 calls through it. Asking for `-mem` is rejected: "`-mem can only be used with 'cpp', 'c', or 'ocpp' backends`" | No: it doesn't work with the JIT |
| llvm-faust, soloud | None found [R] | - | No |

So a binding should say plainly that library memory isn't from the context, and make its own wrapper memory honest. Today's wrapper memory:

- **Bug, ffmpeg:** `NewArray` and `New` use the current allocator (`ffmpeg/ffmpeg/module.jai:1076-1078, 288, 979, 1240`), then `close_media` frees with whatever is current then. Opened with a pool and closed outside it, the program aborts with `Default_Allocator received an invalid pointer` at `:308` [V]. Under two counting allocators, allocator A got 3 allocations and 0 frees, and B got 3 frees [V].
- **Same shape, sherpa-onnx:** `read_wave_channels` uses `NewArray` (`sherpa-onnx/sherpa-onnx/module.jai:92`) and `close` frees it with the current allocator (`:103`) [R].
- **Good, faust:** `Faust_Dsp` keeps `allocator` (`faust/faust/module.jai:54`, set at `:740`, used at `:374`). This is the native pattern.
- **Correct exception, sqlite:** `create_function` uses `C.malloc` (`sqlite/sqlite/module.jai:657`) because SQLite frees that memory with `C.free`.
- **Ignored:** `query_all`, `query_row` and `query_value` always use temporary storage (`:533-535`). `query_all` made 0 allocations under a counting allocator [V].

### Temporary storage and who frees what

Rules differ by binding, and sometimes within one [R]:

| Binding | Returned data | Rule stated? |
|---|---|---|
| blake3 | `to_hex` temporary | Yes (`:110`) |
| sqlite | `column` borrowed, `query_*` temporary, errors temporary | Yes (header, `:17-19`) |
| ffmpeg | Frames borrowed, `decoder_names` temporary, names static, errors temporary | Per procedure |
| sherpa-onnx | Results temporary, `Wave` and `Audio` owned until `close` | Yes (`:17-18`), and it warns to call `reset_temporary_storage` in long loops |
| llvm-faust | Nearly everything temporary | Yes (`:6`) |
| faust | Queries temporary, `render` from context with `free_channels` | Yes (`:18`, `:450`) |
| soloud | `render` from context with `array_free`, `calc_fft` borrowed | Per procedure |

Being stated isn't the same as being consistent. Native code rarely returns temporary *data* unasked; it lets the caller write `,, temp`. Temporary *display text* is native.

### Logging and callback context

| Binding | Today | Evidence |
|---|---|---|
| sqlite | SQLite's log goes nowhere unless you use `C.config` | `CONFIG_LOG` reaching a Jai logger works [V] |
| ffmpeg | Default is direct stderr, or `set_ffmpeg_log_handler`, with a fresh context | A clip encode printed `[mpeg4 @ 0x5590...] too many threads...` to stderr [V]. A handler has `context.temporary_storage == null` and the default logger [V] |
| sherpa-onnx | stderr only, with CI paths in the text: `/home/runner/work/sherpa-onnx/.../wave-reader.cc:ReadWave:355`. Errors say "see stderr for why" (`:143`) | [V] |
| llvm-faust, faust | No log routing. Errors return as strings | [R] |
| soloud | Nothing to route | [R] |

Callbacks:

- **sqlite functions** run in a fresh context (`sqlite/sqlite/module.jai:639, 1072`). Its temp-storage handling is careful, but the caller's `context` is lost. This is the largest gap from native.
- **ffmpeg's `log_trampoline`** uses a bare `#Context` (`ffmpeg/ffmpeg/module.jai:1199`), which has no temporary storage [V]. sqlite's own comment says `tprint` "would then allocate for good" (`sqlite/sqlite/module.jai:1070`), so a handler that formats with `tprint` leaks per line [R].
- **Good:** sherpa-onnx's TTS callback (`:632-643`) and faust's UI walk (`:752`) push the caller's context, because they run synchronously.

No thread-locals exist to help: `x: int #thread_local` doesn't parse, and no other spelling appears in the docs or stdlib [V/R].

### Errors

Five styles exist today [R]:

| Style | Where | Native? |
|---|---|---|
| Struct with an enum `code` | sqlite `Sqlite_Error`, soloud `Soloud_Error` | Yes, apart from the field name |
| Struct with a raw `s32` code | ffmpeg `Av_Error`, compared against `AVERROR_*` | Half |
| `error: string` | faust, sherpa-onnx, llvm-faust | Yes, for libraries with nothing to branch on |
| `bool` | sherpa-onnx `add_speaker`, faust `save_bitcode` (`:268`), llvm `link_modules` | Yes where no reason exists |
| Sticky field | `stmt.error`, `media.last_error`, `graph.last_error` | Fine for iterators |

Problems:

- `media.last_error` is never cleared. After a bad stream, a successful loop still reports "opening decoder: Stream not found" [V]. `stmt.error` does this correctly: `rows` clears it (`sqlite/sqlite/module.jai:380`).
- "See stderr for why" isn't an error message (`sherpa-onnx/sherpa-onnx/module.jai:143, 240, 396, 494, 594, 664`). Checking paths first would give most of the reasons [J].
- Errors are easy to drop silently. `jailint`'s `dropped_result` only covers a dropped `bool`: `db := open(...)` and `exec(db, "bad sql")` produced no warning [V].
- Silent failures: `search_speaker` returns `""` for a wrong-length embedding, and `compute_embedding` returns empty for several different causes (`sherpa-onnx/sherpa-onnx/module.jai:678, 756`).

**Should they share a type? No.** Native modules don't, and sharing would need a shared module. They should share a *shape*.

`#must` exists and works, in the per-result form `-> int, Err #must`: discarding, or `h := open("x")`, is then a compile error, and `h, _ := open("x")` is allowed [V]. I wouldn't use it widely, because it breaks quick scripts and every `README` example, but it fits a few calls [J].

### Printing

`print("%", x)` works everywhere with the member-by-member default [V]:

```
Sqlite_Error: {ERROR, 1, "near "nonsense": syntax error", 0}
Open_Flags:   READWRITE | CREATE
Av_Error:     {-2, "opening /nope.mp4: No such file or directory"}
Soloud_Error: {FILE_NOT_FOUND, "File not found"}
```

- **Good:** enums and `enum_flags` print by name. `Stream_Info` prints usefully.
- **Weak:** `Digest` prints as 32 decimal numbers, so you need `to_hex`. `AVRational` prints as `{1, 12800}`. `frame.format` prints as the number `0`, since it's `s32` in C.
- **Bad:** LLVM handles print as bare addresses, as do `Db` and `Voice` handles. That's normal for handles.
- `print_ir` is the right idea for LLVM [V].

A per-type format hook doesn't exist in Basic, so `error_text` is the native answer. Installing a `struct_printer` from a library is opt-in in the stdlib, and two libraries installing one have to chain [R].

### Enums and flags

- **Good:** `Open_Flags` and `Soloud_Flags` are real `enum_flags` (`sqlite/sqlite/module.jai:76`, `soloud/soloud/module.jai:85`). Both are hand-written.
- `c.jai` has no `enum_flags` in any binding [V]: C flags are loose constants such as `AVSEEK_FLAG_BACKWARD :: 1`. That's fine inside `C`, but ffmpeg's public API has no flags type to pass.
- A `#define` set can't become a flags type by itself: `bit_enums_are_flags` exists only on the checkout's generator [R, guide 0.1].
- Magic numbers inside wrappers (`ffmpeg/ffmpeg/module.jai:599`) are invisible to users, so not urgent.

### Slices, strings and hidden C types

No public signature takes a pointer and count pair [V]. Everywhere else:

- **Best:** sqlite and blake3 expose no C types in public signatures.
- **Worst:** 33 of ffmpeg's 74 public signatures name an `AV*` type. `frame.format` is `s32`, so users need `frame_pixel_format(frame)`, and the `s32` widths mean `make_scaler(w, h, .RGB24)` with `w := 640` fails with "argument of type `s64` does not match parameter type `s32`" [V].
- **LLVM** handles are C pointer aliases (`llvm-faust/llvm-faust/module.jai:16-28`), which is a reasonable choice for 110 thin wrappers. Its C enums leak (above).
- **sherpa-onnx** exposes `to_c` (`:148`), returning C types, which is deliberate and documented. Config structs mirror C by design.
- **faust** takes `C.Signal` and `C.Box` (`:627, :646`), which is fine for an advanced API.

### Overloads, defaults, named arguments

This is the bindings' strength:

- **Options structs:** `add_video_stream(*writer, .{width = 640, height = 480})` (`ffmpeg/ffmpeg/module.jai:872`) and `Generation_Options` read as native.
- **Defaults:** `play(engine, speech, volume = 0.8)` and `open(path, flags)` are good.
- **Overload resolution** is good: `bind`, `column`, `mix`, `load`, `play`.
- **Weak spot:** LLVM's `target_machine_create` (`:488`) has six positional parameters, though with defaults, so it's fine.
- **Callbacks with typed user data** (`user: *$T`, `sherpa-onnx/sherpa-onnx/module.jai:332`) are better than `*void`, and misuse gives a clear message [V].

### `for_expansion`, `using`, `#as`

- **Good:** `for row: rows(*q)` and `for frame: video_frames(*media)` [V]. `#as using source: Audio_Source` (`soloud/soloud/module.jai:261-271`) and `Voice_Group` (`:672`) are native inheritance.
- **`flags` ignored:** sqlite asserts `flags == 0` (`sqlite/sqlite/module.jai:378`), but ffmpeg ignores them, so `for <frame: frames(...)` and `for * packet: packets(...)` compile and run forwards by value [V].
- **`*Wav` converts to `*Source` through `#as`** [V]. So SoLoud can take cleanup by pointer without needing an overload per type.
- **Works with `using` too:** `Frame :: struct { using raw: *AVFrame; ... }` gives `frame.width` with new typed fields beside it [V].

### Cleanup naming

| Binding | Today | Safe twice? |
|---|---|---|
| blake3 | Nothing needed | - |
| sqlite | `close(*db)`, `finalize(*stmt)`, `blob_close(*b)` | Yes |
| ffmpeg | `close_media`, `close_media_writer`, `close_scaler`, `close_resampler`, `close_filter_graph`, `free_frame` | Yes |
| sherpa-onnx | `close(*x)` for everything | Yes. The cleanest here |
| llvm-faust | `dispose(x)` by value; `dispose(*jit)` by pointer (`:42, :588`) | **No: second call crashes** [V] |
| faust | `destroy(*x)` | Yes |
| soloud | `deinit(*engine)`, `destroy(x)` by value | **No: second `destroy` segfaults, rc 139** [V] |

Convention proposed [in the conventions section](#conventions-for-bindings): `close(*x)`, always by pointer, always zeroing.

### Import ergonomics

Importing all seven plainly compiles [V]. Procedures overload across modules, so `init`, `close`, `reset`, `destroy` and `finalize` all resolve by their first parameter. That's the native mechanism and it holds up. The real conflicts [V]:

| Name | Where | What happens |
|---|---|---|
| `version()` | blake3, faust | `error[call-procedure-matches-possible]` |
| `C` | **all seven** | **No error: the first import wins.** `C.libversion()` with blake3 imported first gives "module `c.jai` has no exported member `libversion`" |
| `Resampler` | ffmpeg, sherpa-onnx | **No error: the first import wins.** Swapping import order changes the type |
| `render`, `reset`, `write_bitcode`, `reset_params`, `for_expansion` | Several | Resolve by argument. Fine, but using one as a value is ambiguous |
| `open` | sqlite vs `POSIX` | `open("/dev/null", O_RDONLY)` resolved to sqlite's `open` with POSIX imported, since its path parameter is `*u8` |

More findings [V]:

- A program declaring `Stmt` gets `error[declaration-hides-import]`, so generic type names cost users names.
- Named imports don't reach `for_expansion`, as the guide says, but there are two more ways out: a local `using Sqlite;`, or `for_expansion :: Sqlite.for_expansion;` at file scope. The second works for only one module: a second alias didn't overload, and the error remains.
- Importing `String` at faust's module scope (`faust/faust/module.jai:22`) doesn't leak to importers, so `#import` placement is cosmetic. Inconsistent, but harmless.

**Verdict [J]: import-safe by convention, namespacing optional.** Keep names plain and overloaded on a first parameter. Prefix anything that takes no arguments, and every type with a generic name.

### Compile-time use

**Tested [V]:** a copy of each module with `,no_dll` removed, and a `.so` made by `cc -shared -Wl,--whole-archive`:

| Binding | `.so` size (archive) | `#run` result |
|---|---|---|
| blake3 | 99 KB (104 KB) | `hash("hello")` matched `b3sum`; hashed its own source file; the same on the checkout |
| sqlite | 1.5 MB (2.0 MB) | Created tables, queried, iterated `rows` at compile time and under `-interp` |
| soloud | 908 KB (1.2 MB) | Rendered speech with the null driver in `#run` |
| ffmpeg | 13 MB (19 MB) | Version and decoder list. Needs `-Wl,-Bsymbolic -Wl,-z,notext` because its asm has non-PIC relocations |
| sherpa-onnx | 37 MB (74 MB) | Version strings |
| llvm-faust, faust | 117 MB, 129 MB | **Abort:** `CommandLine Error: Option 'o' registered more than once!`. `--whole-archive` pulls in objects that conflict, and `-Bsymbolic` doesn't help. An export-limited link might, but it isn't worth doing [J] |

In every case the final program still statically linked the `.a`: `ldd` showed no sign of the library in any of those that ran, and `nm` showed the symbols inside for blake3, sqlite and ffmpeg.

**Traps [V]:**

1. **No `.so` and no `,no_dll` silently uses the system library.** `strace` showed `#run` opening `/usr/lib/libsqlite3.so.0`, and blake3 likewise. A different system version would give different results with no warning. Keep `,no_dll` when there's no `.so`.
2. **C calling back into interpreted code fails.** `create_function` inside `#run` gives `cannot suspend compile-time body dependency ... across a native callback`. Touching the function first with another `#run` doesn't help. That needs a Jacket change.
3. **Editors can't run it.** The checker's sandbox doesn't link native libraries, so `jailint` reports `lint-incomplete` and doesn't lint bodies in that program. `Extensions/Service` is the intended route to this kind of thing in editors [R], and I didn't try it.
4. **Cross builds:** `-check -os windows` and `-check -target aarch64-apple-darwin` both passed with a Linux `.so`, and compile-time code runs on the host [V]. Running on a macOS or Windows host wasn't tried. macOS should be `-dynamiclib -Wl,-all_load` [J]. Windows is harder, because a `.dll` needs exports and its import library would be named the same as the static one [J].

**This `link.jai` pattern gets it all [V, both toolchains]:**

```jai
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export
#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%lib/linux-x64/libblake3.so", #filepath)) blake3_lib :: #library "lib/linux-x64/libblake3";
    else                                                                   blake3_lib :: #library,no_dll "lib/linux-x64/libblake3";
} // and so on per platform
```

With no `.so`, a runtime program builds as today, and `#run hash(...)` gives the existing clear error, not the system library. With a `.so`, it works. A `.so` can also be built on demand from a `#run` in `link.jai` with the consumer's own `cc`, which I ran [V], but that writes into the module folder and runs a linker during ordinary builds, so I'd prefer an explicit tool [J].

### Tools

**`jailint` [V]:** nearly clean. Counts on `module.jai` through each project: blake3 1 `broken_doc_link`, ffmpeg 1 `broken_doc_link`, sherpa-onnx 2 `index_only_loop`, llvm-faust 2 `unused_import`, the rest 0. Each run checked 1 file, so the guide's 743 warnings from `c.jai` don't appear in project runs.

**`jaifmt --check` [V]:** gives diffs of 2 lines in blake3, 302 in sqlite, 395 in ffmpeg, 0 in sherpa-onnx and llvm-faust, 138 in faust and 1,053 in soloud, counting both sides of each change. What I sampled is alignment of `::` in enums and tables. A choice of style: either run it or set the formatter's rules, but don't leave it failing.

**`jacket doc` [V]:**

| Binding | Result | Items, of which procedures |
|---|---|---|
| blake3 | OK, 1 broken link, 2 indented-code warnings | 32, 12 |
| sqlite | **Fails:** 5 unlinked type names | 875, 54 |
| ffmpeg | **Fails:** 6 unlinked type names, 27 warnings | 1,657, 75 |
| sherpa-onnx | OK | 398, 53 |
| llvm-faust | OK | 1,569, 102 |
| faust | OK | 520, 53 |
| soloud | OK, 3 warnings | 721, 159 |

Generated C swamps every page, because `#import,file` in a module's folder counts as its own files [R, `jacket-doc.md:309`]. Moving it to a `c/module.jai` subfolder makes it a separate documented module, and sqlite's site build then succeeds [V].

Every example is an indented block, so none runs. A fenced block ran as a test under `jacket test`, against the static archive, with no other change: `PASS doc: blake3.hash#1` [V].

**`jailsp` [V, driven over LSP]:** hover shows signatures, doc comments, and `[links]` that resolve to `file:line`. `db.` completes `handle`, which is unavoidable. Go-to-definition works. So doc comments directly improve the editor experience. By the metrics above, 294 of the 399 public procedures in soloud, llvm-faust and sherpa-onnx have none directly above them.

**Debugger [V, gdb]:** `jacket debugger` gives the setup line. Native-looking values appear with no work from us:

```
e = {code = ERROR, extended = 1, message = "near \"nonsense\": syntax error", offset = 0}
f = READWRITE | CREATE
people = count 1 = {{name = "Ada", age = 36}}
```

Visualizers are for `Basic` types, with no user hook [R]. This argues again for typed fields over `*void`, `s32` and raw `*AVFrame`. There's nothing further to do.

**Lint notes are free [V]:** `} @UseResult` on a getter gives `unused_result`, and `} @Opens` on an opener gives `unclosed_resource: t is opened by open_thing but nothing closes it`, on our own procedures with multiple returns. `@FreesArgument` applies only to bodiless declarations [R]. No binding uses these yet.

### Compile-time diagnostics

| Misuse | Message today | Good? |
|---|---|---|
| `column(q, 0, Foo)` | `#assert failed: column: unsupported type`, pointing at the module, with the call as a note, then a note about OS or CPU configuration | OK |
| `audio_samples(f, string)` | `T must be u8, s16, s32, s64, float32 or float64` | Good |
| `bind(q, 1, Foo.{1})` | **Compiles.** Fails at run time (`sqlite/sqlite/module.jai:283-286` goes to `bind_any`) | **Bad** |
| `create_function(db, "f", (x: *int) -> int {...})` | `error during compile-time execution: assertion failed` with a stack trace (`:1003`) | Poor |
| `set_filter_parameter(v, 0, "wet", 1.0)` | `cannot cast string to u32` in the module's source (`soloud/soloud/module.jai:820`) | Poor |
| `for row: open(":memory:")` | A clear `no-visible-iterating` | Good |

`#modify` puts a message at the call, as a note on the overload [V]:

```
d8.jai:4:23: error[call-no-overload-matches-arguments]: no overload of `bind` matches these arguments
m1/module.jai:8:9: note: #modify rejected the arguments to `bind`: sqlite.bind: cannot bind a value of type Foo; use an integer, float, ...
```

### Installation

| Way | Result [V] |
|---|---|
| `jaic app.jai -import_dir path/to/sqlite` | Works, but it's a flag per binding per build |
| Copy the module to `modules/` beside the program | Works with plain `jaic`, and needs nothing else. 512 KB for blake3. The simplest flow |
| `[project] import-path` in `jacket.toml` | Works, with `jacket run` |
| `jacket dep add <repo> --name sqlite --module sqlite/sqlite` | **Works with this repo's layout today**, with `jacket run` and with two bindings at once, given a tag and no root `[package]`. Plain `jaic` doesn't find it, and each binding is its own full clone |

- Nobody has documented the `jacket dep` flow, and the repo has no tags, which a version range needs. A root `[package]` breaks it: `[package] name is jai-bindings, but its module folder is called blake3`. So don't add one.
- The real repo's `.git` is 69 MB, and each dep clones it. Large archives are gitignored, so fetched bindings still need their fetch step [R].

### Binary size and link time

[V], build from `jaic` with Cranelift, on this machine. Baseline hello is 546 KB, 0.11 s.

| Program | Build | `-check` | Size | text+data |
|---|---|---|---|---|
| blake3/hello | 0.11 s | 0.05 s | 654 KB | 420 KB |
| soloud/hello | 0.08 s | 0.03 s | 1.4 MB | 1.1 MB |
| sqlite/hello | 0.15 s | 0.06 s | 2.2 MB | 1.8 MB |
| ffmpeg/hello | 0.31 s | 0.06 s | 11 MB | 9.6 MB |
| ffmpeg/transcode | 0.40 s | 0.07 s | 14 MB | 12 MB |
| sherpa-onnx/hello | 1.4 s | 0.03 s | 38 MB | 31 MB |
| llvm-faust/hello | 1.2 s | 0.03 s | 55 MB | 47 MB |
| llvm-faust/emit_object | 1.4 s | 0.03 s | 72 MB | 62 MB |
| faust/hello | 2.0 s | 0.04 s | 101 MB | 87 MB |

- Link time isn't a problem anywhere.
- **Archive members already give pay-for-what-you-use.** A program calling only `ffmpeg_version()` was 557 KB, and listing decoders pulls in 11 MB. Merged `ld -r` objects (sherpa-onnx, by design) can't drop anything.
- `-link_arg -Wl,--gc-sections`: faust 101 MB to 87 MB, others under 1%. They'd need `-ffunction-sections` at build time, and it's a consumer flag anyway, since modules can't add link arguments [R]. Sqlite is one amalgamated object, so it's all or nothing.
- **Avoid linking everything [J]:** soloud and sqlite are small enough. ffmpeg's size follows `--disable-everything` and its list. LLVM's and faust's are inherent. Not worth more work, apart from building small ones with `-ffunction-sections` when next rebuilt.

### Zero setup: fetching on import

The `#run` approach in the guide's section 4.5 works, and a program-wide module parameter makes it opt-in [V]:

```jai
#import "needs"()(AUTO_FETCH = true);     // with AUTO_FETCH := false in the module's second list
```

It ran the fetch on first build, skipped it on the second, and the same on the checkout. Today's message for a missing archive is `error[cli-failure]: library 'lib/linux-x64/libneeds' not found: looked for libneeds.a, ...`, which doesn't say what to do. A `#run` check gives a real one at compile time, and it fires under `-check` too, which today passes with no archive [V]:

```
error[metaprogram-report]: needs: the archive for linux-x64 isn't here (.../libneeds.a). Get it with:
    jaic .../tools/fetch.jai -interp
or import with #import "needs"()(AUTO_FETCH = true).
```

**Verdict [J]:** keep "builds never touch the network" as the default, as Jacket's own docs do ("A build never downloads anything"). Add the friendly message to every fetched binding, which has no downside. Offer `AUTO_FETCH` as a program parameter. It's reasonable, but it's the smaller win.

### Module parameters

- **Program parameters (second list)** are shared by every importer, so types stay the same [V for setting one, R for the rest]. Use only these.
- **First-list parameters** create separate instances with distinct types: a `Db` from `#import "sqlite"(X = 1)` isn't a `Db` from a library importing plain `sqlite` [R]. Avoid.
- **Build options can't vary:** the archive is prebuilt, so a parameter can't change `SQLITE_THREADSAFE`. Runtime choices already exist (`Open_Flags.NOMUTEX`). A `THREADSAFE` parameter isn't useful.
- **Thread safety defaults:** sqlite is serialized (`SQLITE_THREADSAFE=1`, `sqlite/tools/build_libs.jai:16`). soloud and ffmpeg document it per feature. Fine as is.
- **Debug modes:** nothing here needs one, apart from possibly a checked mode for handle use. Not worth adding yet [J].

### Binding by binding

- **blake3.** The smallest and closest to native. Fix: the zero `Hasher` gives a wrong digest silently: `h: Hasher; update(*h, "hello");` gave `c051...` where the correct value is `ea8f...` [V]. Make it auto-initialize, or assert. `to_hex` being temporary is defensible as display text. `version` needs a prefix.
- **sqlite.** The most native API, with `Sqlite_Value`, `row_as`, `create_function` from any procedure. Fix: context in callbacks, the allocator for `query_*`, `#modify` on `bind`, `close` for statements.
- **ffmpeg.** The hardest case. It's excellent where it hides FFmpeg (`write_frame` converting and timestamping, `Video_Settings`), and it's C-shaped where frames appear. Fix: the allocator bug, `last_error`, a `Frame` type, error kinds.
- **sherpa-onnx.** The best cleanup convention here, and a clear header stating its rules. Fix: stderr-only errors, and returned data from temporary storage.
- **llvm-faust.** A thin typed layer, which suits it: the user wants LLVM's model. Fix: `dispose` isn't safe twice. Otherwise, doc comments and cleaner enum names.
- **faust.** A good model for `allocator` storage and context restoration. Fix: `destroy` naming, `version`, and `begin_lib_context` could be a macro.
- **soloud.** The best use of `#as` and default arguments. Fix: by-value `destroy` crashes on a second call. `s32`-free parameters would help (52 signatures use `u32` or `s32`), and so would `$E` constraints.

## 2. What native would look like

Both programs below compiled and ran with both toolchains [V]. They're trimmed here, and the named files are complete. The "native" versions use a **scratch** copy (`native/mods/sqlite`, patched by `native/patch_sqlite.py`) and a **scratch** layer (`native/mods/nf`). The repo's bindings weren't changed.

### sqlite

Today (`native/sq_today.jai`):

```jai
#import "Basic";
#import "sqlite";

Note :: struct { id: int; title: string; words: int; }

load_notes :: (db: Db) -> [] Note, Sqlite_Error {
    return query_all(db, Note, "select id, title, words from notes where words > ? order by id", 2);
}

main :: () {
    db, err := open(":memory:");
    if err.code { print("%\n", err.message); exit(1); }
    defer close(*db);

    err = exec(db, "create table notes(id integer primary key, title text, words int)");
    if err.code { print("%\n", err.message); exit(1); }

    insert := prepare(db, "insert into notes(title, words) values (?, ?)");
    defer finalize(*insert);
    for string.["first", "second", "third"] exec(insert, it, it_index * 2);

    notes, read_error := load_notes(db);                 // always temporary
    for notes print("%: % (% words)\n", it.id, it.title, it.words);

    e := exec(db, "insert into nosuch values (1)");
    if e.code print("failed: % (%)\n", e.message, e.code);

    // Runs in a fresh context: not this one's logger, allocator or #add_context.
    create_function(db, "shout", shout);
    print("%\n", query_value(db, string, "select shout('hi')"));
}
```

Native (`native/sq_native.jai`):

```jai
#import "Basic";
#import "sqlite";
C :: #import "sqlite/c";                         // only if you want the raw API, under the name you choose

Note :: struct { id: int; title: string; words: int; }

SCHEMA :: "create table notes(id integer primary key, title text, words int)";
#run {                                           // A typo in the schema is a build error.
    db := open(":memory:"); defer close(*db);
    err := exec(db, SCHEMA);
    assert(err.code == .OK, "bad schema: %", error_text(err));
}

#add_context request_id: int;

main :: () {
    context.logger = my_logger;
    context.request_id = 7;
    use_context_logger();                        // SQLite's own log arrives at my_logger

    db, err := open(":memory:");
    if err.code { log_error("%", error_text(err)); exit(1); }
    defer close(*db);

    exec(db, SCHEMA);

    insert := prepare(db, "insert into notes(title, words) values (?, ?)");
    defer close(*insert);                        // one verb
    for string.["first", "second", "third"] exec(insert, it, it_index * 2);

    notes := load_notes(db,, temp);              // the caller decides: temp, a pool, or the heap to keep it
    for notes print("%: % (% words)\n", it.id, it.title, it.words);

    e := exec(db, "insert into nosuch values (1)");
    if e.code print("failed: %\n", error_text(e));

    create_function(db, "shout", shout);
    print("%\n", query_value(db, string, "select shout('hi')",, temp));
}

shout :: (s: string) -> string {
    log("shout on request %", context.request_id);   // the caller's context: its logger and #add_context
    return tprint("%!", s);
}
```

Output, confirming the context and logging behavior:

```
3: third (4 words)
[log ERROR] sqlite (1): no such table: nosuch in "insert into nosuch values (1)"
failed: ERROR: no such table: nosuch
[log NONE] shout on request 7
hi!
```

Verified patterns, each applied in `patch_sqlite.py`:

| Pattern | How | Effect on sqlite's 49 tests |
|---|---|---|
| `C` private, `C :: #import "sqlite/c"` | `#scope_module` around `C`. The same types as the module: `db.handle` passes straight to `C.*` | 14 uses in tests need the one import line |
| `error_text(err)` | Added | - |
| `close(*stmt)`, `close(*blob)` | Overloads | - |
| `#modify` on `bind`'s `$T` | Bad types fail while compiling | All pass |
| `query_*` from `context.allocator` | `copy_string`, not temporary | **16 fail, every one only reporting a leak** |
| Callback in the caller's context | `C.set_clientdata(db, KEY, *context, null)` around `C.step`, read by the trampoline with `C.get_clientdata(C.context_db_handle(ctx), KEY)`, falling back to today's fresh context | All pass |
| `use_context_logger()` | `CONFIG_LOG` to the captured logger | - |
| `#run` | `.so` beside the archive | Program still statically linked |

The test framework's leak check catches exactly the migration work, so that's a good test of the breaking change: each test needs `,, temp` or a free.

One limit, which I didn't test: two threads stepping one shared connection at once would overwrite the stored context pointer [J]. So document it, and treat concurrent connection-sharing as the case where the fresh context stays correct.

### ffmpeg

Today (`native/ff_today.jai`):

```jai
main :: () {
    media, err := open_media("clip.mp4");
    if err.code { print("%\n", err.message); exit(1); }
    defer close_media(*media);

    index := best_stream(*media, .VIDEO);
    if index < 0 { print("no video\n"); exit(1); }
    info := media.streams[index];
    print("% %x% % at %/% fps\n", info.codec_name, info.width, info.height, pixel_format_name(info.pixel_format),
          info.frame_rate.num, info.frame_rate.den);

    scaler := make_scaler(info.width, info.height, .RGB24);
    defer close_scaler(*scaler);

    for frame: frames(*media, index) {
        if frame_seconds(frame) < 1 continue;
        rgb, scale_error := scale_frame(*scaler, frame);
        if scale_error.code { print("%\n", scale_error.message); exit(1); }

        out: String_Builder;
        print_to_builder(*out, "P6\n% %\n255\n", rgb.width, rgb.height);
        plane := video_plane(rgb, 0);
        for y: 0..plane.height - 1 append(*out, plane_row(plane, y).data, plane.row_bytes);
        write_entire_file("frame.ppm", builder_to_string(*out));
        break;
    }
    if media.last_error.code { print("%\n", media.last_error.message); exit(1); }
}
```

Native (`native/ff_native.jai`):

```jai
main :: () {
    use_context_logger();                          // FFmpeg's chatter arrives at context.logger, not stderr

    media, err := open("clip.mp4");
    if err.kind == .NOT_FOUND { log_error("no such clip"); exit(1); }
    if err.kind { log_error("%", err.message); exit(1); }
    defer close(*media);                           // frees with the allocator that opened it

    for frame: video_frames(*media) {
        if frame.seconds < 1 continue;             // a field, typed, not a helper on a C struct

        scaler := scaler_for(frame.width, frame.height, .RGB24);
        defer close(*scaler);
        rgb, scale_error := scale(*scaler, frame);
        if scale_error.kind { log_error("%", scale_error.message); exit(1); }

        out: String_Builder;
        print_to_builder(*out, "P6\n% %\n255\n", rgb.width, rgb.height);
        for y: 0..rgb.height - 1 { r := row(rgb, y); append(*out, r.data, r.count); }
        write_entire_file("frame.ppm", builder_to_string(*out));
        break;
    }
    if error_of(media).kind log_error("%", error_of(media).message);
}
```

Both wrote byte-identical images [V: `cmp`]. Verified patterns in `native/mods/nf/module.jai`:

- `Frame :: struct { using raw: *AVFrame; pixel_format: Pixel_Format; seconds: float64; }`: C fields stay reachable through `using`, and `frame.pixel_format` is typed. It's a value type passed by value.
- A `for_expansion` yielding `Frame`, with `#assert(flags == 0, "...")`, and clearing `last_error` at the start.
- `Ffmpeg_Error { kind; code; message; }`, mapping `AVERROR_*` to `.END_OF_FILE`, `.NOT_FOUND`, `.INVALID_DATA`, `.OUT_OF_MEMORY` and `.OTHER`, in the shape `Extensions` uses.
- `Media` storing `allocator`, with `close` pushing it before freeing.
- `close` as one verb across `Media` and `Scaler`.
- `Pixel_Format :: AVPixelFormat`, so the name changes while `.YUV420P` and the rest stay as they are.
- A log handler that forwards to the captured `context.logger`, using `sprint` and `free` since the callback has no temporary storage. Under `.VERBOSE`, it printed `MY LOGGER [255 VERY_VERBOSE_ONLY] AVIOContext: Statistics: 68082 bytes read, 2 seeks` [V, `hooks/f_log.jai`].

Note the difference between the two: SQLite calls back synchronously, so the whole context can be restored. FFmpeg calls back from worker threads, so only the logger can safely cross. Capture it, and use a fresh context for everything else.

## 3. Recommendations

"Breaking" means existing user code stops compiling or behaves differently. For renames, keep the old name for a release: `#deprecated "use close(*x)"` compiles on an alias [V], though I didn't see it warn when called from the same file.

### Repo-wide conventions

| Priority | Recommendation | Value | Cost | Breaking? |
|---|---|---|---|---|
| 1 | Adopt [Conventions for bindings](#conventions-for-bindings) in `MAKING_BINDINGS.md` | High: all new bindings start right | Small | No |
| 2 | `.so`-aware `link.jai`, plus `tools/make_shared.jai` | High: `#run` is the most Jai-like thing here | Small, and it needs each CI platform's linker recipe | No |
| 3 | Fenced doc examples, doc comments on all public procedures | High: hover docs, tested examples | Medium, mostly mechanical | No |
| 4 | Move `c.jai` to `c/module.jai`, with `C` private | High: fixes the doc site and `C` silently resolving by order | Small per binding | **Yes:** users add `C :: #import "x/c";` |
| 5 | A friendly missing-archive message | Medium | Small | No |
| 6 | Document `jacket dep add ... --module`, and tag releases | Medium | Small | No |
| 7 | `} @UseResult` and `} @Opens` notes | Medium: free lint coverage | Small | No, only new warnings |
| 8 | `#modify` on polymorphic entry points | Medium | Small | No: errors only move earlier |
| 9 | Decide on `jaifmt` and get CI enforcing it | Low to medium | Small | No |

### Shared helper code

**No shared runtime module [J].** Each binding must be usable alone, and a shared module adds an import path, a version to keep compatible, and type identity issues. Native modules don't share error types anyway.

**Do share by copying**, as a template and a check, not a dependency: put `with_callback_context` and log-flag mapping in `tools/binding_support.jai`, have each binding `#load` its own copy, and make CI confirm the copies match. Add a `tools/make_shared.jai`, since that part is build-time and `tools/build_common.jai` already shows the pattern.

### Per-binding fixes

| Priority | Binding | Fix | Cost | Breaking? |
|---|---|---|---|---|
| 1 | ffmpeg, sherpa-onnx | Store the allocator, or use `[..]`. **Bug: crash** | Small | No |
| 2 | soloud, llvm-faust | Cleanup by pointer, zeroing, safe twice. **Bug: crash.** `*Wav` already converts to `*Audio_Source` | Small | **Yes:** `destroy(x)` becomes `close(*x)` |
| 3 | blake3 | The zero `Hasher` must work or fail. **Bug: wrong digest** | Small | No |
| 4 | blake3, faust | Rename `version` to `blake3_version` and `faust_version` | Small | **Yes** |
| 5 | ffmpeg, sherpa-onnx | `Resampler` gets a prefix, at least in one | Small | **Yes** |
| 6 | ffmpeg | Clear `last_error` when an iterator starts, and `#assert` `flags` | Small | Behavior: mild |
| 7 | sqlite | Callbacks in the caller's context | Medium | Behavior: the callback sees your context, not defaults |
| 8 | sqlite | `#modify` on `bind`, `create_function` | Small | No |
| 9 | ffmpeg, sqlite | `use_context_logger()`, opt-in | Small | No |
| 10 | sherpa-onnx | Check paths before calling C, and say which file is missing | Medium | No |
| 11 | All but blake3 | `close(*x)` as the one verb. Keep `init` and `deinit` for soloud's engine | Medium | **Yes, with aliases** |
| 12 | sqlite, llvm-faust, sherpa-onnx, faust | Returned data from `context.allocator` | Medium to large | **Yes: leaks otherwise.** `,, temp` restores the old behavior at each call |
| 13 | ffmpeg | `Frame`, `Ffmpeg_Error` with `kind`, non-`s32` parameters, `Pixel_Format` aliases | Large | **Yes** |
| 14 | ffmpeg, soloud, sherpa-onnx | Take `int` for sizes in signatures | Medium | Rarely: literals keep working |
| 15 | sqlite, soloud, ffmpeg | `kind` and `.NONE`, in place of `code` and `.OK` | Small | **Yes,** low value by itself. Do it only alongside other breaks [J] |

### Changes in Jacket

Nothing here blocks the above. In order of value [J]:

1. **A non-`system` `#library` shouldn't resolve to a system library at compile time.** `#library "lib/x/libfoo"` with no `.so` beside it loads `/usr/lib/libfoo.so` [V]. It should be an error, which would also remove the need for `,no_dll`.
2. **Allow native callbacks into compile-time code** (`cannot suspend compile-time body dependency`). It would enable `create_function` in `#run` [V].
3. **A way for modules to add link arguments**, or `--gc-sections` by default [R: modules can't].
4. **A per-type print hook in Basic.** `Digest` as hex and `AVRational` as `1/25` would just work, and libraries wouldn't compete over one `struct_printer` [R].
5. **`dropped_result` for error results**: named `error:` or a type ending `_Error`, and not just `bool` [V].
6. **`[doc] exclude`**, or a note to hide raw declarations [R: none found].
7. **`jacket dep` sharing one clone** for several `--module` entries, or a sparse checkout [V: separate clones].
8. **Static-library-aware `#run`:** linking a temporary shared library from the `.a` automatically [J]. This would make the whole `.so` question disappear.

### Not worth doing

- **Routing `context.allocator` into C libraries by default.** Possible only for SQLite, and process-wide. The hook doesn't work on faust's JIT, and the others have none.
- **Installing a `struct_printer` from each library.** Opt-in in the stdlib, and they'd have to chain. `error_text` and `to_hex` cover the need.
- **A shared error type or a shared runtime module.** See above. Neither is native.
- **Auto-fetch by default.** It conflicts with Jacket's rule and surprises in CI. Opt-in is fine.
- **First-list module parameters and build-option parameters.** Distinct types, and prebuilt archives can't vary.
- **Compile-time use for faust and LLVM.** 117 to 129 MB, and it needs a curated export list.
- **Renaming modules.** `#import "sherpa-onnx"` works, hyphen and all, and `llvm-faust` is odd but harmless.
- **`#must` everywhere.** A compile error for every ignored error breaks all quick scripts [J]. Use `@UseResult` and a future lint instead.
- **Wrapping every C API.** Keep `C` for the remainder.
- **Pure Jai ports for `#run`** (like BLAKE3 in Jai). The `.so` is far cheaper, and `-interp` runs at about 1 MB/s [guide 4.4].
- **Hiding handle fields.** `db.handle` shows in completion, and Jai has no private fields.

## Conventions for bindings

*Written to be merged into `MAKING_BINDINGS.md`. "Must" rules were verified as compiling; the reason is given where it isn't obvious.*

The test for every decision: would someone who didn't know this wraps C guess it? Compare against `stdlib/Extensions`, not against `xxHash` or `stb_image`.

### Names

- Procedures are `snake_case`, types are `Capitalized_Snake`, constants and enum members are `UPPER_SNAKE`. Enum members drop the C prefix: `.RGB24`, never `.AV_PIX_FMT_RGB24`.
- Overload on the first parameter rather than adding a type to the name: `close(*media)`, not `close_media(*media)`. Overloads across modules resolve by type, so `init`, `reset` and `close` are safe.
- **Anything taking no arguments gets the library's name:** `sqlite_version()`, never `version()`. These can't resolve by type.
- **A type with a generic name gets the library's name:** `Sqlite_Error`, `Ffmpeg_Resampler`. When two modules export the same type name, the first import silently wins, so a generic `Resampler` or `Reader` can change meaning with import order. A program can't declare that name either (`declaration-hides-import`). Distinctive names such as `Voice` and `Hasher` may stay bare.
- Don't use `get_` unless there's a matching `set_`.
- A name means the same thing as in the stdlib: `finalize` isn't cleanup.

### Layout of the raw API

- The generated code goes in `<lib>/c/module.jai`, with `link.jai` beside it.
- `C` is private:

  ```jai
  #scope_module
  C :: #import,file "c/module.jai";
  #scope_export
  ```

- Users who want raw calls import it under the name they choose: `C :: #import "sqlite/c";`. It's the same module, so `db.handle` passes straight to it. Say so at the top of `module.jai`.
- Public signatures don't name `C.*` types, except in an advanced section marked as such.
- Don't put raw names at the top level, because they'd show up in plain imports.

### Lifetime

| You got it from | You release it with |
|---|---|
| Any C-backed handle: `open*`, `make_*`, `create_*`, `compile_*`, `prepare` | `close(*x)` |
| `init(*x)`, on a struct you declared | `deinit(*x)` |
| A slice or string returned by value | `free`, `array_free` |
| A returned struct holding allocations | `free_<noun>(*x)` |

- `close` takes a pointer, zeroes the struct, and is safe twice and on a zero or failed value. So this always works:

  ```jai
  x, err := open_thing();
  defer close(*x);
  if err ...
  ```

- For several handle types sharing a base, take the base by pointer. `*Wav` converts to `*Audio_Source` through `#as using`.
- Never `destroy`, `dispose`, `release`, `deinit_x` or `close_x`.
- **The zero value must work or fail clearly.** Never let an uninitialized struct produce wrong results. Use lazy initialization or an assertion. Native example: `Hash_Table`.
- Add `} @Opens` to procedures that acquire something, so `jailint` reports `unclosed_resource`.

### Memory

Write exactly one sentence at the top of `module.jai` saying what the C library allocates and that it isn't `context.allocator`. Don't route the library's memory to `context.allocator` by default. It lives across many contexts, and a temporary allocator would corrupt it. An opt-in process-wide `use_allocator(a)` is fine where a hook exists.

For what the wrapper itself returns or keeps:

| What | Comes from | Example |
|---|---|---|
| Data the caller wants | `context.allocator`, and the caller writes `,, temp` for temporary use | `query_all`, `transcribe`, `render` |
| Display text | Temporary storage, and it says so | `error_text`, `to_hex`, `print_ir`, `error.message` |
| Data viewed in place | Borrowed, and it says for how long | `column`, frames from an iterator |
| Names that never change | Static, and it says so | `codec_name` |

- Anything a wrapper allocates and later frees must store `allocator: Allocator` and `push_allocator` it before freeing, or use `[..]`, which carries its own. `close` may run under a different allocator.
- Every procedure returning a string or slice says which row applies.

```jai
Media :: struct { ...; allocator: Allocator; }
open_media :: (...) { m.allocator = context.allocator; ... }
close :: (m: *Media) { if !m.handle return; push_allocator(m.allocator); ... ; m.* = .{}; }
```

### Errors

The result comes first and the error last.

- **The library has failures callers branch on:** a struct and an enum, as `Extensions` does.

  ```jai
  Thing_Error_Kind :: enum u8 { NONE; NOT_FOUND; INVALID; OUT_OF_MEMORY; OTHER; }
  Thing_Error :: struct {
      kind: Thing_Error_Kind;
      code: s32;       // the library's own number
      message: string; // temporary
  }
  // One line, in temporary storage: "no error", or "NOT_FOUND: opening x".
  error_text :: (error: Thing_Error) -> string { ... }
  ```

- **Only a message:** a named `error: string`, empty on success, so `if error` reads naturally.
- **Yes or no, with no reason available:** `ok: bool`, which `jailint`'s `dropped_result` already checks.
- Don't make callers compare C constants.
- Don't say "see stderr". If C reports a reason only on stderr, check what you can first, and name the missing file.
- Don't fail silently with an empty result.
- An iterator can't return an error: use a field, `stmt.error`, documented on the iterator, and clear it when a loop starts.
- Errors never need freeing.
- Each binding defines its own type. Don't share one.

### Callbacks

Hide `#c_call` and take a Jai procedure and typed user data: `user: *$T, f: (user: *T, ...)`.

| C calls back | Context to use | Pattern |
|---|---|---|
| Synchronously, during your call | **The caller's** | Put `*context` in the thunk, then `push_context t.caller.* { ... }` |
| Synchronously, during a later call on the same handle | **The caller's** | Store `*context` on the handle for the duration of the call. sqlite: `set_clientdata` |
| On a thread C created | **A new one**, with temporary storage and the captured logger | Below |

A bare `#Context` has no temporary storage, so `tprint` and `log` allocate for good inside it. Give it its own:

```jai
with_callback_context :: (body: Code) #expand {
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();
        #insert body;
    }
}
```

### Logging

- If the library can log through a hook, provide `use_context_logger()`. It captures `context.logger` and `context.logger_data` and is opt-in, as the hook is usually process-wide. Map severity to `.ERROR`, `.WARNING`, `.VERBOSE_ONLY` and `.VERY_VERBOSE_ONLY`.
- If the library only writes to stderr, say so in the README.
- A wrapper logs nothing by itself. It returns errors.

### Types and enums

- Use real `enum` and `enum_flags` in signatures, never bare integers. Hand-write them when the generator doesn't produce them.
- Use `int` for counts and sizes and `string` and `[] T` for buffers, and do the C conversion inside. `xx` has no place in caller code. A `w := 640` must be able to pass straight to a width.
- Hide a C struct behind a Jai struct with `using raw: *C_Struct` when callers need its fields, and add typed fields beside it. A raw pointer stays available as `.raw`.
- Options with many fields go in a struct with defaults: `.{width = 640, height = 480}`.

### Printing

- Check `print("%", x)` on every public struct. Enums and member names should read properly.
- Provide `error_text` for errors.
- For values whose default print is useless, provide one procedure returning temporary text (`to_hex`).
- Don't install a `struct_printer`.

### Iteration

```jai
for_expansion :: (r: Stmt_Rows, body: Code, flags: For_Flags) #expand {
    #assert(flags == 0, "rows() goes forward, by value");
    ...
}
```

- Always assert on the flags you don't support.
- Say how long `it` lasts.
- Tell users in the README that `for` needs a plain import. A local `using Name;` also works.

### Compile-time diagnostics

- Every polymorphic public procedure either accepts any `T` or rejects it at the call:

  ```jai
  bind :: (s: Stmt, index: int, value: $T) -> Sqlite_Error
  #modify {
      info := cast(*Type_Info) T;
      if info.type == .INTEGER || info.type == .FLOAT || info.type == .ENUM || info.type == .BOOL return true;
      return false, tprint("sqlite.bind: cannot bind a %; use an integer, float, ...", T);
  }
  { ... }
  ```

- `#assert(false, "...")` messages start with `library.procedure:` and list what's allowed.
- Don't let a bad type reach a run-time check, or a `cast` deep inside the module.

### Compile-time use

`link.jai` uses the shared build only if it's there, and otherwise stays `,no_dll`, so `#run` can never silently use a system library:

```jai
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export
#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%lib/linux-x64/libthing.so", #filepath)) thing_lib :: #library "lib/linux-x64/libthing";
    else                                                                  thing_lib :: #library,no_dll "lib/linux-x64/libthing";
}
```

- Never remove `,no_dll` without this check.
- Provide `tools/make_shared.jai`, which runs `cc -shared -o libthing.so -Wl,--whole-archive libthing.a -Wl,--no-whole-archive`. For archives with non-PIC assembly, add `-Wl,-Bsymbolic -Wl,-z,notext`.
- Add a test that runs `#run` when the `.so` exists.
- A `.so` under about 2 MB may be committed, for the platforms where it's been run.
- Say in the README what works in `#run`, and that callbacks from C into `#run` code don't yet.

### Missing archives

A fetched archive's module checks for it at compile time and says what to run:

```jai
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
#run {
    PLATFORM := "linux-x64";   // from your OS and CPU, as in link.jai
    path := tprint("%lib/%/libthing.a", #filepath, PLATFORM);
    if file_exists(path) return;
    compiler_report(tprint("thing: the archive for % isn't here. Get it with:\n    jaic %../tools/fetch.jai -interp", PLATFORM, #filepath));
}
```

Builds never touch the network by default. If a binding offers fetching on import, it's a program parameter, off by default: `#module_parameters()(AUTO_FETCH := false);`.

### Module parameters

Use only the second list (program parameters), so every importer shares one set of types. Use them only for what can't be decided at run time. Don't add parameters for anything the prebuilt archive fixes.

### Documentation

- `module.jai` starts with a comment: what it does, a runnable example, the memory rule, and how to reach the raw API.
- Every public declaration has a comment directly above it, with its first sentence saying what it does. Mention failure and ownership. Skip what the signature says.
- Examples are fenced, never indented:

  ````jai
  // ```jai
  // assert(to_hex(hash("hello")) == "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f");
  // ```
  ````

  A plain `jai` fence runs under `jacket test`, so end it with an `assert`. Use `jai,no_run` for anything needing files or devices, and `jai,ignore` for fragments.
- Link names as `[close]`, so hovers link too. Resolve every `broken_doc_link`.
- Add `} @UseResult` to pure getters.
- Before submitting: `jailint`, `jaifmt --check`, `jacket test`, and `jacket doc <lib> --check --no-test-examples`.

### Getting it into a project

Every README shows, in this order:

1. Copy `<lib>/` into `modules/` beside your program. It needs nothing else.
2. `jaic main.jai -import_dir path/to/<lib>`.
3. `jacket dep add <repo> --name <lib> --module <lib>/<lib>`, then `jacket run`.

## Advice for chromaprint

Apply now, whether or not the conventions are adopted [J]:

- `chromaprint_version()`, not `version()`. Make `C` private, in `chromaprint/c/module.jai`.
- `Fingerprinter` holding the handle, with `close(*f)` by pointer, zeroing, safe twice. A zero `Fingerprinter` must fail with a clear error, never give a wrong result.
- Take `[] s16` for audio and `int` for sizes. Do no `s32` work in callers.
- From my memory of its C API, which you should check against the header: `chromaprint_get_fingerprint` allocates with its own allocator. Copy into `context.allocator`, then call `chromaprint_dealloc` right there, so users never see C memory. Doc-comment: "from `context.allocator`; `,, temp` is fine." If you store an allocated buffer, store `allocator` too.
- Errors: nothing to branch on, so `error: string` last, empty on success. `start`, `feed` and `finish` only return a failure flag, so name the failing call in the message.
- A `fingerprint_file`-style one-call procedure, for the common path.
- `enum` for the algorithm (`.TEST1` to `.TEST5`, with the C prefix stripped), default `.TEST2`.
- Use the `.so`-aware `link.jai`, and add `tools/make_shared.jai`. It's small, so `#run` fingerprinting at compile time should work, as blake3's did.
- Fenced doc examples with an `assert`, and comment everything public. No indented blocks.
- `} @UseResult` on `Fingerprinter` getters, `} @Opens` on the opener.

## Appendix: experiments

All under `/projects/jai-bindings/.scratch/native-feel/`. `env.sh` selects the release, and `env-checkout.sh` the checkout.

| Path | Shows |
|---|---|
| `ct/ct1.jai`, `ct/ct2.jai` | blake3 and sqlite in `#run`, with `.so` beside `.a` |
| `ct/t3`, `ct/t4` | No `.so`: the system library is used. `t4/strace.txt` is the proof |
| `ct/all/v_*.jai` | Compile-time ffmpeg, soloud, sherpa-onnx; LLVM and faust aborting |
| `ct2/blake3/link.jai`, `ct2/app.jai`, `ct2/rt.jai` | The `.so`-aware pattern, both ways, both toolchains |
| `ct2/od/` | `.so` built on demand from `#run` |
| `ct2/dt/` | Fenced doc example running under `jacket test` |
| `alloc/a_sqlite.jai`, `a_ffmpeg.jai`, `a_pool.jai`, `a_tmp.jai` | Allocator behavior and the crash, callback context contents |
| `hooks/s_malloc.jai` | SQLite memory and log through Jai |
| `hooks/f_log.jai` | FFmpeg's log through `context.logger` |
| `hooks/f_mem.jai` | Faust's memory manager: unused with the JIT, and `-mem` refused |
| `imp/a*.jai`, `b*.jai`, `c*.jai`, `names.py`, `metrics.py` | Import clashes, name lists, signature metrics |
| `print/p*.jai`, `print/g.jai` | Printing, and the gdb session |
| `diag/d*.jai`, `diag/m1/` | Compile-time messages, `#modify`, `#must` |
| `safety/s*.jai` | Zero `Hasher`, double cleanup, iterator flags, sticky `last_error`, lint on dropped errors |
| `misc/asptr.jai`, `misc/lm/`, `misc/use.jai` | `*Wav` to `*Source`, `#deprecated`, `@UseResult`, `@Opens` |
| `fetch2/` | Friendly missing-archive message and `AUTO_FETCH` |
| `dep2/` | `jacket dep add --module` on this layout |
| `rawmod/` | Private `C`, `#import "sqlite/c"`, and doc-site results |
| `lsp/lsp.py` | Driving `jailsp`: hover, definition, completion |
| `size/` | Binary sizes and timings |
| `tools/` | Lint, format and doc logs |
| `native/` | Section 2: today and native versions, `patch_sqlite.py`, `mods/nf/`, `test_after.txt` |
