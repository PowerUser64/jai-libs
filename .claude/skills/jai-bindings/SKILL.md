---
name: jai-bindings
description: Create, extend or debug statically linked Jai bindings to C or C++ libraries using the Jacket toolchain and this repository's layout. Use when asked to add a library to this repo, wrap a C API for Jai, run or fix Bindings_Generator, debug `#library` link errors or C++ runtime clashes, or make a binding pass CI on another platform.
---

# Jai bindings

The full walkthrough is in `docs/MAKING_BINDINGS.md`, with `docs/JAI_BINDINGS_GUIDE.md` as the deep reference. Read the walkthrough before starting a new binding. This file holds the decisions and failure modes that are easy to get wrong.

## Start here

1. Check the toolchain with `jacket --version`. A release has `native-libs`, which the generator and HTTP need. A build from a source checkout does not: it needs `JAIC_STDLIB=<checkout>/stdlib`, and can compile modules but not run generators or fetchers.
2. Each binding is one folder, `bindings/<name>/`, with a `jai-libs.toml` that `build.jai` finds by itself (archive name and examples; see step 8 of the walkthrough): the module (`module.jai`, `c/`, `lib/`) with its `tests/`, `examples/`, `tools/` and `vendor/` beside it. Programs use `-import_dir bindings` (and `-import_dir libs` for the pure-Jai libraries), and examples inside a binding `-import_dir ..`. Ports, rewritten in Jai, are in `ports/`; a GPL one is never imported by anything else.
3. Read the closest existing binding: `blake3` (small C), `sqlite` (rich C API), `ffmpeg` (upstream configure, huge headers), `sherpa-onnx` (C++ contained behind a C API), `llvm-faust`, `faust` (C++ library plus shim, merged with a dependency), `soloud` (C++ compiled directly from Jai, no upstream build system).
4. Find the library's C API. If there's only C++, plan a small `extern "C"` shim. Do not point the generator at headers that include the STL: it never finishes.

## Decisions already made

- Prebuilt static archives, because Jacket can't compile C. They live on GitHub releases, never in git: `tools/fetch.jai` and `tools/prebuilts.sha256` (see docs/MAKING_BINDINGS.md), and the `no-binaries` workflow enforces it.
- One merged archive per platform, because `#library` can't order dependent archives: unreferenced ones are dropped, and `link_always` ones link first.
- Generated code private in `c/module.jai` (`C :: #import,file "c/module.jai"` under `#scope_module`), `c/link.jai` holding the `#library` lines, `module.jai` hand-written, following the Conventions section of the walkthrough.
- `chromaprint` is the best model of the conventions, since it was written to them from the start.
- Generators run as programs (`jaic tools/generate.jai -interp`), because `#run` fails in 0.44.0.
- Scripts are Jai, with `tools/build_common.jai`. Upstream's own configure or CMake may run only on the maintainer path.
- Consumers need Jacket and a linker. Nothing else.

## Always check

- **Generated `c.jai`:** extern globals without `#elsewhere` read 0 with no error. Search for them after every generation.
- **`filename` in generator options has a path:** a bare name can match a system library.
- **`long` and `wchar_t`:** they change size on Windows, so a header using them needs per-platform handling.
- **Fresh clone:** run `tools/build_libs.jai` from a clean `git clone`. Leftover files have hidden real bugs here.
- **Both toolchains,** if the user works from a source checkout: stdlib signatures differ slightly.
- **The zero value and a second `close`:** neither may crash or give a wrong result. Test both.
- **Names that take no arguments or are generic types:** prefix them. Otherwise the first import wins silently.
- **Combined link:** `jaic build.jai -interp -- integration`. Bundled libraries such as `dr_wav` or a C++ runtime are what clash.
- **`git ls-files`** after building examples: their output must not be tracked.

## Diagnosing link errors

| Symptom | Cause | Fix |
|---|---|---|
| `undefined reference` to a dependency's symbol | Two archives, and one was dropped or linked first | Merge into one archive |
| `__gxx_personality_v0`, `std::` undefined | Jacket adds no C++ runtime | Merge the runtime and localize it with `ld -r` plus `objcopy --keep-global-symbols`; on macOS use system `c++` |
| `multiple definition of std::...` | Two bindings each embed a runtime | Localize each binding's runtime, or share one |
| `no linker for ...` | No linker driver installed | The user needs `cc`, Xcode tools, or Visual Studio tools |
| Windows link errors in Git Bash | Git's `/usr/bin/link.exe` shadows MSVC's | Use PowerShell or a developer prompt |
| `foreign procedure ... is not available here` | `-interp` or `#run` calling a static library | Build natively |
| `required native library uuid could not be loaded` (Windows, in `#run`) | A `link_always` system library with no DLL | Add `,no_dll` to it |
| A published `.so` gives "not available here" in CI only | It needs a newer glibc than the runner's | `tools/make_shared.jai`, which uses `zig cc` with a 2.28 floor |
| C++ exceptions stop being caught in a combined program, or `.eh_frame` warnings, on Ubuntu 22.04 | `ld -r --gc-sections` with binutils 2.38 broke the archive's unwind tables | Drop `--gc-sections` from `ld -r`; link a test program and check for the warning, which jaic doesn't show |
| `__isoc23_*` at the consumer | Archive built against a new glibc | Build on an old runner, or `zig cc -target ...gnu.2.28` |

## Reporting honestly

Say which platforms ran, which only compile-checked and which were not attempted, and never write "cross-platform" on the strength of `-check`. Only a CI run on that platform proves linking and ABI. Run tests rather than trusting a summary, and check whether tests were skipped: a passing run without models hides the inference tests. If a requirement can't be met, say so in the README and the final report.
