# Making a binding

How to add a library to this repository. Follow the steps in order, and copy from an existing binding rather than starting empty: [chromaprint](../bindings/chromaprint/) follows the Conventions below most closely, [blake3](../bindings/blake3/) is the smallest, [sqlite](../bindings/sqlite/) shows a fuller API, and [sherpa-onnx](../bindings/sherpa-onnx/) shows how to contain a C++ library. [JAI_BINDINGS_GUIDE.md](JAI_BINDINGS_GUIDE.md) has the deeper reference, including what was tested and how.

## Before you start

You need [Jacket](https://github.com/matteopolak/jacket) 0.45.0, a C compiler, and `llvm-nm` for the generator. Consumers of your binding will need only Jacket and a linker.

Two facts shape everything below:

- **Jacket can't compile C.** So each binding ships prebuilt static archives, one per platform.
- **Jacket's link line can't order dependent archives.** So each platform gets exactly one merged archive.

Bind a C API. If the library only has a C++ one, write a small `extern "C"` shim and bind that: the generator can't get through headers that pull in the STL.

## 1. Lay out the folder

One folder, `bindings/mylib/`, is both the module people import and everything around it:

```
bindings/mylib/
├── module.jai              the API you write by hand
├── c/module.jai            generated, never edited, and private
├── c/link.jai              picks the archive for each platform
├── lib/<platform>/         libmylib.a, or mylib.lib on Windows
├── tests/
├── examples/hello.jai
├── tools/
│   ├── build_libs.jai      builds the archive for this machine
│   └── generate.jai        regenerates c/module.jai
├── vendor/include/         pinned copies of the headers
├── README.md
└── jacket.toml
```

A program imports it with `-import_dir path/to/bindings`, which makes every binding here importable by name. Inside the folder, `..` is that import directory, so examples build with `-import_dir ..`.

`jacket.toml`:

```toml
[project]
entry = "examples/hello.jai"
import-path = [".."]

[test]
paths = ["."]
```

A module nested inside, like sqlite's `orm`, needs `paths = ["../mylib", "../mylib/inner"]` instead: with `"."` listed, `jacket test` skips the nested one.

The platforms are `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`.

## 2. Build the archive

Write `tools/build_libs.jai`, using the helpers in [tools/build_common.jai](../tools/build_common.jai). It must do nothing when the archive already exists, rebuild on `-- force`, and have a working path for all five platforms, even those you can't run yourself.

```jai
#load "../../../tools/build_common.jai";

URL    :: "https://example.com/mylib-1.2.3.zip";
SHA256 :: "<sha-256 of that file>";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "mylib.lib"; else name := "libmylib.a";
    output := tprint("lib/%/%", host_platform(), name);
    if file_exists(output) && !wants_force() return;

    fetch_and_unpack(URL, SHA256, ".build/mylib.zip", ".build");
    objects := compile_c(string.[".build/mylib-1.2.3/mylib.c"], ".build/obj", .[]);
    archive_objects(objects, output);
}
```

Run it with `jaic tools/build_libs.jai -interp`, then:

- **Glibc:** check `nm -u` on the archive for new symbols such as `__isoc23_*`. CI builds on the oldest Ubuntu runner for this reason. Locally, `zig cc -target x86_64-linux-gnu.2.28` gives a low floor.
- **Which glibc a page names** is found by linking, and not from the symbols. Link the whole archive with older and older versions, for `aarch64` too. The lowest with which it links is the number:

  ```sh
  echo 'int main(void) { return 0; }' > empty.c
  zig cc -target x86_64-linux-gnu.2.28 empty.c -Wl,--whole-archive lib/linux-x64/libname.a -Wl,--no-whole-archive -lm -lpthread -ldl -lrt -lunwind -o linked
  ```

  `nm -u` misleads here: `stat`, `fstat`, `lstat` and `mknod` are in `libc.so.6` only since 2.33. Before that they're in `libc_nonshared.a`, which every link brings in, so an archive that names them works with older versions. Names that really raise the number are `fcntl64` (2.28) and `__libc_single_threaded` (2.32, from libstdc++).
- **Windows:** output must be linkable by MSVC, built with `/MD`.
- **C++ libraries:** Jacket never adds a C++ runtime to the link, and two archives that each embed one can clash. Prefer containing it, as `bindings/sherpa-onnx/tools/build_libs.jai` does: `ld -r` everything into one object with the runtime, then `objcopy --keep-global-symbols` so only the C API stays visible. On macOS, link the system libc++.
- **Dependencies:** merge them all into the one archive (`ar -M` on Linux, `libtool -static` on macOS, `lib.exe` on Windows).
- **Rebuild speed:** the `publish-prebuilts` workflow keeps a ccache per library and platform (Linux and macOS). `compile_c` uses it when `JAI_LIBS_CCACHE=1`, and CMake builds through `CMAKE_C_COMPILER_LAUNCHER`/`CMAKE_CXX_COMPILER_LAUNCHER`, so a script driving CMake should pass the environment through. Locally, the same variables work with your own ccache.
- **Download only through `download` or `fetch_and_unpack`,** in `tools/build_common.jai`, which refuse under `build.jai ... offline`. Anything else that reaches the network, such as a `git clone`, calls `die_if_offline` first, and `tests/submodule/network_search.jai` lists what may.
- **Never commit compiled files.** Archives, `.so` files and objects go on a release of this repository, whatever their size, and the `no-binaries` workflow fails if one is added to git. Add `tools/fetch.jai`, which calls `fetch_prebuilt` and checks downloads against `tools/prebuilts.sha256`; copy [blake3's](../bindings/blake3/tools/fetch.jai). `build.jai` runs it when the archive is missing or a newer release is listed.
- **Licenses:** put every upstream license text the compiled code needs under `vendor/licenses/`, including those of whatever it bundles, and list each in `license_files` in `jai-libs.toml`. Packages hold that folder, and `tools/package.jai` refuses to make one if a listed file is missing, or a library with an archive lists none.

Always test the script from a fresh clone. Leftover files hide bugs: a `get_absolute_path` call that returns an empty string for a folder that doesn't exist yet got past every local run this way.

## 3. Choose the archive for each platform

`c/link.jai`, with paths relative to the file:

```jai
#if OS == .LINUX && CPU == .X64        mylib_lib :: #library,no_dll "../lib/linux-x64/libmylib";
else #if OS == .LINUX && CPU == .ARM64 mylib_lib :: #library,no_dll "../lib/linux-arm64/libmylib";
else #if OS == .MACOS && CPU == .ARM64 mylib_lib :: #library,no_dll "../lib/macos-arm64/libmylib";
else #if OS == .MACOS && CPU == .X64   mylib_lib :: #library,no_dll "../lib/macos-x64/libmylib";
else #if OS == .WINDOWS && CPU == .X64 mylib_lib :: #library,no_dll "../lib/windows-x64/mylib";
else #assert(false, "mylib: no prebuilt library for this OS and CPU");
```

System libraries the archive needs go here too, as `#system_library,link_always "pthread";`. A library name must be a string literal, which is why this is an `#if` chain. To let a small library run at compile time in `#run`, copy the `.so`-checking version in [chromaprint's c/link.jai](../bindings/chromaprint/c/link.jai): without that check, removing `,no_dll` can silently load a system copy of the library.

## 4. Generate the raw declarations

`tools/generate.jai`:

```jai
#import "Basic";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    // Keep the path in the name: a bare name can silently match a system library of the same name.
    array_add(*o.libraries, .{filename = "lib/linux-x64/libmylib", identifier = "mylib_lib"});
    o.generate_library_declarations = false;   // link.jai owns the #library lines
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/mylib.h");
    array_add(*o.strip_prefixes, "mylib_");
    array_add(*o.strip_prefixes, "MYLIB_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);
}
```

Run it with `jaic tools/generate.jai -interp`. Calling it from `#run` failed in 0.44.0; in 0.45.0 a small header generated from `#run` too, but the generators here all run as programs. Then read the output, because the generator has known problems:

| Problem | What to do |
|---|---|
| `extern` globals lose `#elsewhere`, so they silently read 0 | Search for them, and fix with a visitor: set `decl.foreign_name` and `decl.library` |
| Function-like macros are dropped (`SQLITE_TRANSIENT`, `AVERROR`) | Write them by hand in `module.jai` |
| Parameters named after keywords, such as `context`, don't compile | Post-process the generated text |
| `#assert`s for nested structs don't compile | Set `generate_compile_time_struct_checks = false` |
| `long` and `wchar_t` differ on Windows | Generate per platform or patch those fields, with Windows-only layout asserts |
| Headers under `/usr/include` are treated as system headers and omitted | Vendor the headers |
| `va_list` functions are stripped | Wrap in C, or use a `*void` parameter in callbacks and test on each platform |
| `SomeFcn*`, where the header has `typedef void SomeFcn(...)` (a function type, not a pointer), was written as `*SomeFcn` before 0.45.0 | It's `SomeFcn` in Jai. Someone who follows `*SomeFcn` passes a pointer to a variable, and C jumps into it. Check with the header, and don't hide it with `xx` in the wrapper |

Never edit `c/module.jai` by hand: change `tools/generate.jai`. The `generated` workflow fails when the committed file isn't what the generator writes. To see for yourself, run `jaic tools/check_generated.jai -interp -- <lib>` from the repo root.

## 5. Write the API

This is what makes it a binding worth using. `module.jai` loads the generated code privately and exposes a Jai API, following [Conventions](#conventions):

```jai
#import "Basic";

#load "raw.jai"; // C, the generated code

Thing :: struct { handle: *C.thing; }

open_thing :: (path: string) -> Thing, error: string {
    handle: *C.thing;
    code := C.open(temp_c_string(path), *handle);
    if code != 0 return .{}, to_string(C.strerror(code));
    return .{handle}, "";
}

close :: (thing: *Thing) {
    if thing.handle C.close(thing.handle);
    thing.* = .{};
}
```

Aim for what a good C++ wrapper gives its users:

- **Strings and slices:** take `string` and `[] T`, and do the C conversion inside. Returned data comes from `context.allocator`, and each procedure says who owns what it returns.
- **Errors as values:** multiple returns with the error last and a readable message, so callers never compare C integers.
- **Cleanup that suits `defer`:** `close(*thing)` is safe to call twice, and a zero value fails clearly rather than crashing.
- **Overloads and polymorphism:** `bind(stmt, 1, value)` for any type, `column(stmt, 0, string)`.
- **`for` over things:** `for row: rows(*query)`, using `for_expansion`. It needs a plain `#import`, so keep your public names safe to import plainly, and leave raw names in `C`.
- **Callbacks:** take a Jai procedure with typed user data, and hide the `#c_call` trampoline. A callback running on a thread C created needs a fresh `#Context`, which has no temporary storage until you give it some.

## 6. Test and demonstrate

Tests go in `tests/` and run with `jacket test`:

```jai
#import "Basic";
#import "Extensions/Testing";
#import "mylib";

opens_and_closes :: (t: *Test) {
    thing, error := open_thing("x");
    expect_equal(error, "");
    close(*thing);
} @test
```

- Check real behavior against values you know independently: upstream's test vectors are best, and independent tools come next.
- Cover error paths, not only success.
- Don't use the network or commit media. Generate data in the test, and have anything needing a large download skip itself with a clear message.

Compare floats with `assert_that(error, less_than(0.01))`, `at_most`, `greater_than`, `at_least` or `expect_near`, and not with `expect(error < 0.01)`: on the official compiler that one can't fail with a NaN. `tests/nan` says where a test does it. Nor with `if error > 0.01 expect(false)`, which a NaN passes everywhere, and for the worst of many use testkit's `max_or_nan`, as `max` loses a NaN. Where none can come, `if a == b` may stay with `// no NaN: why` on its line. A limit written as a sum of plain numbers is a float32, so write `at_most(cast(float64) 1 + 1.0e-12)`.

For float comparisons, golden files, oracle data, a test folder, skips and audio measurements, use [libs/testkit](../libs/testkit/README.md) rather than writing them again: add `"../../libs"` to `import-path` in the binding's `jacket.toml`, `libs/testkit/**` to its workflow's paths, and `#import "testkit";` beside `Extensions/Testing`. In particular:

- `expect_all_close(got, want, .{ absolute = 1.0e-6, relative = 1.0e-5 })` reports the worst element and how many are off; `.{ ulps = 4 }` counts in the element type.
- `dir := test_dir(t);`, first in the test, instead of `temp_dir(t)`, whose name Jacket 0.44.0 and 0.45.0 let the first `tprint` overwrite.
- `skip_unless_model(t, path, "fetch it with tools/fetch_model.jai")` and `env_or_skip(t, "VARIABLE", what)` skip with the standard message.
- `expect_golden_floats("golden/x.f32", got, tolerance)`; a maintainer regenerates goldens with `TESTKIT_UPDATE_GOLDEN=1 jacket test`, which is refused in CI.

Add `examples/hello.jai`, which must run with no arguments or downloads, and examples for each main use. Examples write their output to a gitignored location.

Fence the examples in doc comments, ending in an `assert`, and `jacket test` runs them as tests.

### Tests that change files

On 2026-12-10 a test called `rm(home, recursive = true, force = true)`, trusting the guard it was testing to refuse. The guard was switched off at the time, and part of a real home folder was deleted. A test must be harmless even when the code it tests is wrong.

- **Never aim a call that deletes, moves, overwrites or changes permissions at a real home, root, system or working folder,** not even to check that it's refused. Test a refusal by calling the code that decides it, with nothing that could carry it out: split the decision from the deletion, or give it a model of a file system in memory.
- **Never pass a destructive command as text,** such as `"; rm -rf /"` to check quoting. Use `"; echo injected"`.
- **Work in a new folder the test makes itself,** inside the one `jacket test` gives it. Not `/dev/shm`, not a fixed name in `/tmp`, not the working folder.
- **Pass every path through a check before the call,** one that ends the program if the path is empty, outside that folder, has `.` or `..` in it, or goes through a link. [libs/shell/tests/helper/scratch.jai](../libs/shell/tests/helper/scratch.jai) does this: `file_delete(inside(path))`. The check must not use the library under test.
- **A test with relative paths stops if it didn't get into its own folder.** Check after changing directory, not only the error it returned.
- **Code that's been broken on purpose, to see a test fail, must have nothing real to delete.** If it decides or carries out a deletion, run it only against a model.
- Keep tests on a real file system few: what only the system can show, such as permissions, links and read-only files.

## 7. Write the README

It's for someone who knows some Jai and has never heard of this repository. It says what's the case for somebody who uses the library today, in the present tense: "Windows is untested", not "it was tried only on Linux". Leave out how we got here, plans, dates, CI run numbers and branches. Aim for at most 150 lines, 200 for a large library, and 100 for one that has only types. [zstd's](../bindings/zstd/README.md) is the model, and [dsp's](../libs/dsp/README.md) for a large one. The sections, in this order, without those that have nothing to say:

| Section | What's in it |
|---|---|
| `# name` | What it does and for whom, in two to four sentences, and the table of platforms, license, what it needs at run time, and status |
| Quick start | A complete program that has been run, and the command |
| Install | The same text in every README, but for the names |
| API | A table of calls. A large library has a section for each area |
| Good to know | Untrusted input, errors, memory, threads |
| Limits | What's missing, known bugs, and what isn't tested |
| Examples | A table |
| The raw C API, Using it at compile time | |
| Testing | Which platforms the tests run on and what they compare with. Only claim what has been run |
| License | What a program that's distributed has to come with |

- **Other pages,** beside the README: `MAINTAINING.md` says how the library is built, generated and checked. `CHANGELOG.md` lists the changes that can break a program, under "After <version of the last package>", newest first. Long reference material gets a page with its own name.
- **Links** out of the library's folder are absolute (`https://github.com/PowerUser64/jai-libs/...`), because a package holds only the folder, without `tools/` and `tests/`.
- **Code:** a block that starts with `jai` is a complete program, and one that starts with `jai,ignore` is a part of one.

## 8. Add it to the repository

1. Add `bindings/mylib/jai-libs.toml`, which [build.jai](../build.jai) finds by itself: no list to edit, so adding a library doesn't restart other libraries' CI.

   ```toml
   archive = "mylib"          # lib<archive>.a, or <archive>.lib on Windows; leave it out for pure Jai
   run = ["hello"]            # examples run with no arguments or downloads
   compile = ["transcode"]    # examples that only compile here
   windows_needs = []         # optional: libraries whose archives its programs also link on Windows
   needs = []                 # optional: other libraries its module imports. `libs` provides them and the package index lists them; its package doesn't hold them
   shared = []                # optional: platforms whose release also holds a .so for `#run`, such as ["linux-x64"]
   ```

   `needs` means only what the library itself imports: `examples` checks every `#import` in its module's files against it: every `.jai` file outside folders named `examples`, `tests`, `tools`, `benches`, `vendor` or `lib`, at any depth, and any file those `#load`. A single file in `examples/` uses only its library and what that `needs`, and declares nothing; not its `windows_needs`, which `libs` fetches only on Windows. An example that needs anything else is a project of its own, a folder with a `jacket.toml` for its import paths and its own `jai-libs.toml`, and the library's lists don't mention it:

   ```
   bindings/rnnoise/examples/resample/
       resample.jai
       jacket.toml        # [project] import-path = ["../../.."]
       jai-libs.toml      # needs = ["rnnoise", "soxr"], run = ["resample"]; or compile = [...] for programs that only compile here
   ```

   `jaic build.jai -interp -- examples <lib>` fetches what those files list before building, while `libs <lib>` fetches only what the library needs, and it fails if an example imports a library it doesn't declare. A module in a `modules/` folder beside the importing file, or beside the main program, counts as that and not as the library, when it holds `<name>.jai` or `<name>/module.jai`, as the compiler searches. Examples find libraries by relative paths inside this repository, which is fine: nobody needs to install them.

2. Add `.github/workflows/mylib.yml`, modelled on [blake3.yml](../.github/workflows/blake3.yml). Its paths are its own folder, `tools/**` without what no library reads (the lines with `!`, which come last, as the last pattern that matches a file decides), and the shared workflow files. Markdown starts nothing, unless a test reads it, as sqlite's does. Not `build.jai`: the integration workflow runs `build.jai` over every library whenever `build.jai` or any `jai-libs.toml` changes, on Linux and Windows at once and on macOS within a day.
3. Use it in [tests/integration/all_bindings.jai](../tests/integration/all_bindings.jai) and [tests/demo/demo.jai](../tests/demo/demo.jai), which catch symbol clashes. In the integration test, write `test_mylib`, whose checks' messages begin with `mylib: `, and call it from `main` with `run("mylib", test_mylib)`. It fails if a library with an archive, or one in `libs/`, has no such test.
4. Add it to both tables in [README.md](../README.md): the libraries table, and the licenses table with its license.
5. Publish: set `version` in `jai-libs.toml` and `VERSION` in `tools/fetch.jai`, push, then `gh workflow run publish-prebuilts.yml -f lib=mylib -f version=<version> -f mode=release --ref <your branch>`. Without `mode=release` it only builds, tests and packs, which is worth doing first: the packed files and their checksums are the run's artifacts, and `-f platforms=linux` leaves out macOS and Windows. Raise one library's version at a time, and pull after each release, which commits its checksums: the index and consumer checks fail while a manifest names a version that isn't published. For a library with an archive it builds on all five platforms from an empty `lib/`, and tests what it built. Then it makes the release's files (`mylib-<platform>.tar.gz`, `mylib-windows-x64.zip`, `mylib-<version>.json`, `SHA256SUMS`, and `mylib-<version>-source.tar.gz` when the manifest has `source`), uploads them to a draft `mylib-<version>`, checks the draft and publishes it and commits `tools/prebuilts.sha256`. It's refused if it doesn't fit the published packages that it needs, or those that need it: see below. A library with nothing compiled gets `mylib-any.tar.gz` and `.zip`. Add `-f test=true` to that and a version like `1.2.3-test1` for a trial, which is a prerelease, stays out of the index and commits nothing. Publish a version only once, and use `<version>-1` for a rebuild: people have the first one's checksums. The workflow refuses a version that exists, and the repository's immutable releases setting is on, so a tag that was published can't be used again even when its release is deleted. Also add the library to `tests/packages/all_libraries.jai` and `tests/packages/programs.jai`. A copyleft library lists upstream's archives in `source = ["<url>#<sha256>"]`.

   To publish a library again, raise its version on a branch made for releases, in a clone with nothing else on that branch: `.github/release/raise_version.sh <library> <new version> reuse|build|none`. It changes the manifest, `fetch.jai`, a constant such as `MIDI_VERSION`, the README's links to the release and the status page's line about the archive, commits and pushes, and prints the commands that try and publish it. If it stops halfway, run the same command again. It refuses a version that isn't the next one, a binding's version that its `tools/build_libs.jai` doesn't build, and audio-plugin, which is published by hand. Never raise a version anywhere else: until that version is out, the script refuses every other library. With several to publish, do one after another on the same branch, and merge the branch to trunk once, at the end.

   Release from a fresh branch of trunk. GitHub takes a workflow from the branch it's started on, so an older branch releases by its older rules, without the checks described here.

   Then merge the branch to trunk. That's the end of it: the push makes the package index, checks it and publishes it by itself, once for a batch of releases that's merged together. The packages are tried on all five platforms first, which takes two macOS jobs. Look at the `index` run. It ends without publishing, and green, when nothing has changed, or with a warning when a manifest names a version that isn't released yet: the push that brings that release starts it again. It fails if packages don't fit or don't work, or if the new index would take back a library, a version or a source archive that's listed now.

   The index's release also has every library in one download for each platform, `jai-libs-<platform>.tar.gz` or `.zip`. `.github/index/make_all.py` makes them from the published packages and builds nothing, and the same check tries them. A library under the GPL is in a folder of its own there, `modules-gpl`. `.github/index/LICENSE_NOTE.md` is the note about licenses in the release's notes and in the download: a new library under the GPL or LGPL has to be in it, or no index is made. The source archives of those that have one are in the same release. Its README is `.github/index/README_all.md`: the program in it is compiled and run on every platform.

   Whether a version works with the official compiler is in the index as `official`. Never type it. `.github/index/official.py` works it out: a version has a round's result only if its code and its linux-x64 archive are the ones that the round ran. After a round, add its line to `tools/official_status/rounds.txt` and the archives' SHA-256 to `archives.txt`. That push makes a new index if a published version's result changes.

   By hand, `gh workflow run index.yml --ref <branch>` tries an index and publishes nothing, without macOS unless you add `-f check=all`. To publish one after a repair: `gh workflow run index.yml --ref trunk -f publish=true`. If a library is dropped, that push fails, as it has to be meant. Name exactly what goes: `-f publish=true -f removed=mylib` for a library, `-f removed=mylib@1.2.3` for one version, with commas between several.

   **When one library needs another** and both changed, publish the needed one first. The tests here use both as they are in the repository, and whoever downloads the packages gets the needed one as it was published. `.github/index/packages_fit.sh` type-checks packages that need each other, as published, for all five targets and without a Mac. It runs in `publish-prebuilts` for the new package, and in `index` for the latest of all. It goes by `needs` in `jai-libs.toml`, so an example's own needs aren't covered.

   A change that breaks the packages which need this one, such as a new name for a procedure, is refused. It's best to keep the old name beside the new one for a version. If that can't be:

   1. Publish the needed library with `-f unfit=<each published package that it breaks>`. Exactly those must not fit: one that's named and fits is an error too. From then on, who downloads the newest of both without the index has a pair that doesn't compile.
   2. Publish each of those again, right after. With more than one, name those that are still to come, as they're checked together: with ggml, `unfit=whisper,llama`, then whisper with `unfit=llama`, and llama with nothing.
   3. Merge to trunk when all of them are out. The index knows no exceptions, so it stays as it was, with the old pair, and its runs are red until all fit.

   audio-plugin's examples' DSP isn't built by that workflow: `tools/faust_aot.jai` makes it on one machine. To publish it, put the files in a folder as they sit under `examples/` and run `tools/package.jai` once per platform with that folder, then upload the results the same way: to a draft, and publish that when all files are there. Nothing checks by itself that it fits what's published, so first:

   ```sh
   python3 -I .github/index/make_index.py PowerUser64/jai-libs index.json as-published                       # never publish this one
   python3 -I .github/index/fetch_platform.py index.json linux-x64 related related <folder with the .json and linux-x64's file>
   .github/index/packages_fit.sh related fit                                                                 # on linux-x64. Up to 7 GB of memory
   ```

## 9. Check it

On your machine:

```sh
jaic build.jai -interp -- libs mylib
jaic build.jai -interp -- test mylib
jaic build.jai -interp -- examples mylib
jaic build.jai -interp -- integration
ldd bindings/mylib/examples/hello.bin     # on Linux: no sign of the library or its dependencies
```

Compile-check other platforms, from inside `bindings/mylib/`:

```sh
jaic examples/hello.jai -import_dir .. -check -os windows
jaic examples/hello.jai -import_dir .. -check -target aarch64-apple-darwin
jaic examples/hello.jai -import_dir .. -check -target x86_64-apple-darwin
```

To run arm64 for real on x64 Linux, cross-build the archive with `zig cc -target aarch64-linux-gnu.2.28`, link with `-target aarch64-unknown-linux-gnu` after `jacket toolchain add aarch64-unknown-linux-gnu`, and run it under `qemu-aarch64 -L <sysroot>`.

A compile-check proves little about linking or ABI. A platform only counts as working once CI has run it there.

### CI platforms

[_platforms.yml](../.github/workflows/_platforms.yml) is the one place that chooses platforms: a branch push runs Linux, `[all platforms]` in the commit message and `workflow_dispatch` run all five.

**Temporary, while a queue of branches merges:** a push to `trunk` skips macOS, so green there means Linux and Windows only, and each run carries a "macOS deliberately skipped" notice. `publish-prebuilts` and `packages` aren't affected.

- **Turning it off:** `gh variable set TRUNK_MACOS_FULL -R PowerUser64/jai-libs --body true`. No commit is needed, and with no variable the skip applies.
- **`integration` and `consumer` run on the Macs at most once a day.** A push to `trunk` runs them on Linux and Windows. Each has a schedule, and its Mac jobs start if `trunk` has changed something that counts since the commit that they tested last. For `consumer` that's its own `paths`, without the tests of its two other jobs. For `integration` it's its `paths` and every library. [decide.py](../.github/macs-daily/decide.py) decides it, and the run's summary says why.
  - **No such change:** no Mac job starts.
  - **A day that was missed, or cancelled before the Macs began,** loses nothing, as the next one goes by the commit that was tested.
  - **A failure** isn't repeated for the same code, but each daily run fails until the Macs are green again. They start on the next day after a push of anything but Markdown. A Mac job that was cancelled after it began, or ran out of time, counts as a failure.
  - **If it wasn't the code,** run the failed jobs of that run again, or start the workflow by hand.
  - **By hand:** `gh workflow run integration.yml --ref trunk`, as before. It counts as tested if both Macs are green, and not at all if they aren't.
  - **After 60 days without activity in the repository,** GitHub turns schedules off. `gh workflow enable integration.yml`, and the same for `consumer.yml`, turns them on again.
- **The full run on trunk.** Don't merge while it runs, because a push cancels the matching dispatched run:
  ```sh
  grep -l '^  workflow_dispatch' .github/workflows/*.yml | xargs -n1 basename \
    | grep -vxE 'publish-prebuilts.yml|mirror-jacket.yml|packages.yml|platforms-check.yml' \
    | xargs -n1 gh workflow run -R PowerUser64/jai-libs --ref trunk
  ```
- **Dispatching without Macs:** `gh workflow run mylib.yml --ref ci/me -f platforms=no-macos` (or `linux`). `integration` takes this input too, and so does `consumer`, for its `submodule` job: anything but `all`, or `-f submodule_only=true`, also skips its long `consumer` job. With `-f platforms=no-macos -f long=true` that one runs too, as a release starts it.

A new workflow follows this by default through `_binding.yml`. One with its own matrix uses `plan: {uses: ./.github/workflows/_platforms.yml}` and `include: ${{ fromJSON(needs.plan.outputs.matrix) }}`, and never names a macOS runner: `platforms-check.yml` fails if it does. A job that needs one by itself, and starts only where `_platforms.yml` chose macOS or by hand, has its line allowed in [check.py](../.github/mac-names/check.py), with the reason. Declare the input with `workflow_dispatch: {inputs: {platforms: {description: "all, no-macos or linux", default: all}}}`.

## Conventions

The test for every decision: would someone who didn't know this wraps C guess it? Compare against `stdlib/Extensions`, not against `xxHash` or `stb_image`.

### Names

- Procedures are `snake_case`, types are `Capitalized_Snake`, constants and enum members are `UPPER_SNAKE`. Enum members drop the C prefix: `.RGB24`, never `.AV_PIX_FMT_RGB24`.
- Overload on the first parameter rather than adding a type to the name: `close(*media)`, not `close_media(*media)`. Overloads across modules resolve by type, so `init`, `reset` and `close` are safe.
- **Anything taking no arguments gets the library's name:** `sqlite_version()`, never `version()`. These can't resolve by type.
- **A type with a generic name gets the library's name:** `Sqlite_Error`, `Ffmpeg_Resampler`. When two modules export the same type name, the first import silently wins, so a generic `Resampler` or `Reader` can change meaning with import order. A program declaring that name silently hides the module's on 0.45.0, and the source checkout refuses it (`declaration-hides-import`). So a test guards a name with `#assert !#exists(Name);` under a plain import, not by declaring it. Distinctive names such as `Voice` and `Hasher` may stay bare.
- Don't use `get_` unless there's a matching `set_`.
- A name means the same thing as in the stdlib: `finalize` isn't cleanup.

### Layout of the raw API

- The generated code goes in `<lib>/c/module.jai`, with `link.jai` beside it.
- `module.jai` says `#load "raw.jai";`, which imports that module as `C`, privately. Copy the file from another binding and change the name in it, nothing else: `tests/raw_modules` compares them all.

- Users who want raw calls import it under the name they choose: `C :: #import "sqlite/c";`. It's the same module, so `db.handle` passes straight to it. Say so at the top of `module.jai`.
- **The raw module.** On Jacket, a module is the same however it's imported. The official compiler takes `#import "sqlite/c"` and `#import,file "c/module.jai"` for two modules with types of their own, so a program's raw call can't take the library's handle. On Jacket `raw.jai` imports by file. On the official compiler it imports by name if the first `sqlite/c` on the import path is this library's own folder, with links resolved, and by file otherwise and when it can't tell. Of seven forms tried on the official compiler (round 9, linux-x64), only a search of the import path gave one module to a program that uses an import path and to one that imports the library by its folder. With an import path that holds it, write `#import "sqlite/c"`; with the library imported by folder, `#import,dir "deps/sqlite/c"`.
- Public signatures don't name `C.*` types, except in an advanced section marked as such.
- Don't put raw names at the top level, because they'd show up in plain imports.
- What's public is listed in `tests/exports/lists/`, and CI compares. After adding or removing a public name, run `jaic tests/exports/check.jai - -write mylib` and read the diff: an import's name or a helper in it belongs under `#scope_module`. Each `#load`ed file starts public, and its scopes don't reach back into `module.jai`.

### Lifetime

| You got it from | You release it with |
|---|---|
| Any C-backed handle: `open*`, `make_*`, `create_*`, `compile_*`, `prepare` | `close(*x)` |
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

- If the library can log through a hook, provide `use_<lib>_context_logger()` (`use_sqlite_context_logger()`): called with no arguments, it can't resolve by type, so it carries the library's name ([Names](#names)). It captures `context.logger` and `context.logger_data` and is opt-in, as the hook is usually process-wide. Map severity to `.ERROR`, `.WARNING`, `.VERBOSE_ONLY` and `.VERY_VERBOSE_ONLY`.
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

`link.jai` uses the shared build only if it's there and loads, and otherwise stays `,no_dll`, so `#run` can never silently use a system library:

```jai
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
LIBRARY_NAME :: "thing";
#if OS == .LINUX && !IS_CROSS_COMPILING Dl :: #import "POSIX";

shared_build_loads :: (name: string) -> bool {
    path := tprint("%../lib/%", #filepath, name);
    if !file_exists(path) return false;
    #if OS == .LINUX && !IS_CROSS_COMPILING {
        if Dl.dlopen(temp_c_string(path), Dl.RTLD_NOW) return true;
        compiler_report(tprint("%: % is here but can't be loaded, ...", LIBRARY_NAME, path), mode = .WARNING);
    }
    return false;
}
#scope_export
#if OS == .LINUX && CPU == .X64 {
    #if #run shared_build_loads("linux-x64/libthing.so") thing_lib :: #library "../lib/linux-x64/libthing";
    else                                                 thing_lib :: #library,no_dll "../lib/linux-x64/libthing";
}
```

- Never remove `,no_dll` without this check. Copy the full version from [chromaprint's c/link.jai](../bindings/chromaprint/c/link.jai).
- Provide `tools/make_shared.jai`, which calls `make_shared_library` from `tools/build_common.jai`. It links with `zig cc -target x86_64-linux-gnu.2.28` and refuses a result needing a newer glibc: a `.so` built with this machine's `cc` needed glibc 2.44, wouldn't load on Ubuntu 22.04 or 24.04, and broke CI. For archives with non-PIC assembly, pass `-Wl,-Bsymbolic` and `-Wl,-z,notext`.
- A system library with no DLL, such as Windows' `uuid`, must be `#system_library,link_always,no_dll`. Without `,no_dll`, any foreign call in `#run`, even `file_exists`, tries to load it and fails.
- Add a test that runs `#run` when the `.so` exists.
- Declare `shared = ["linux-x64"]` in `jai-libs.toml`, for the platforms where it's been run: `publish-prebuilts` then builds the `.so` and puts it in that platform's asset. Don't commit one.
- Say in the README what works in `#run`, and that callbacks from C into `#run` code don't yet.

### Missing archives

Archives are always fetched, so a module checks for its archive at compile time and says what to run:

```jai
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
#run {
    PLATFORM := "linux-x64";   // from your OS and CPU, as in link.jai
    path := tprint("%lib/%/libthing.a", #filepath, PLATFORM);
    if file_exists(path) return;
    compiler_report(tprint("thing: the archive for % isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../build.jai\" -interp -- libs thing", PLATFORM, #filepath));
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

Every README has the Install section of [zstd's](../bindings/zstd/README.md#install), with the library's own name and folder. For a library without an archive, the steps that download one are left out. The steps for Jacket need `--min-release-age 0`: without it, `jacket dep add` refuses this repository, whose tags it can't read as versions.

## Ports

A port is a library rewritten in Jai rather than bound, kept in `ports/<name>/`. It's laid out like a binding, minus `c/`, `lib/` and `vendor/`, and it meets the same requirements, Conventions and tests. Port only when the original is small enough to check line by line, and when binding it would be worse: C++ with no C API, say, or a dependency that can't be linked statically.

- **License first.** A port is a derivative work, so it keeps the original's license, whatever this repository's is. Put the full terms in `LICENSE`, the attributions and any notices the original requires in `NOTICE`, and an SPDX line at the top of every source file. State the license in the README, and add the port to both tables in [README.md](../README.md): the libraries table, and the licenses table with its license.
- **Keep copyleft out of everything else.** A GPL port must never be imported by another library, the integration test or the demo. In `build.jai`, give it an empty archive name; the combined programs only use `bindings/` and `libs/`.
- **Name it for what it is,** and credit the original's authors in the README, not only in `NOTICE`.
- **Test against the original.** Build the original as a reference, as `ports/staffpad-timestretch/tools/oracle` does, and commit its outputs as golden data, so the tests run without it.
- **Workflow:** pure Jai has no archive to provide, so a port's workflow tests directly rather than through `_binding.yml`. See [staffpad-timestretch.yml](../.github/workflows/staffpad-timestretch.yml).

## Traps in the language

| Trap | Instead |
|---|---|
| `#foreign_library` is rejected | `#library` |
| `alloc_string` and `NewArray` take no allocator | `talloc`, or `push_allocator` |
| `slice` isn't found | `#import "String"` |
| `cast(T) a << n` shifts before casting | `(cast(T) a) << n` |
| `cast([] u8) floats` keeps the element count | Set `.data` and `.count` yourself |
| A bare float literal in `..Any` arrives as `float32` | Pass a typed `float64` |
| `x := FLOAT64_INFINITY` (or `FLOAT64_NAN`), and `x := 0.12345678` or `K :: 0.12345678` with 8 or 9 significant digits, are `float32` in 0.45.0 and `float64` on the source checkout (the literals warn `convert-literal-float32`) | `x: float64 = 0.12345678;` |
| `.[0.5, 1.5]` with nothing typing it is `float64` elements in 0.45.0, `float32` on the source checkout | `float64.[0.5, 1.5]` or `float32.[0.5, 1.5]` |
| `operator !` must return `bool` in 0.45.0 | A named procedure |
| `-interp` and `#run` can't call static libraries | Use native builds for tests |
| `-interp` starts in the main file's folder | Use `#filepath`, which ends in `/` |
| `get_absolute_path` is empty for a path that doesn't exist yet | Create it first, or join `get_working_directory()` yourself |
| Git Bash on Windows finds its own `/usr/bin/link.exe` before MSVC's | Build from PowerShell or a developer prompt |
| A fresh `#Context` in a callback has no temporary storage, so `tprint` leaks | Give the callback its own |
| `extract()` is unsupported on Windows | Use `fetch_and_unpack`, which writes entries itself |
