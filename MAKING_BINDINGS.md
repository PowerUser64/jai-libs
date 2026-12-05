# Making a binding

How to add a library to this repository. Follow the steps in order, and copy from an existing binding rather than starting empty: [blake3](blake3/) is the smallest, [sqlite](sqlite/) shows a fuller API, and [sherpa-onnx](sherpa-onnx/) shows how to contain a C++ library. [docs/JAI_BINDINGS_GUIDE.md](docs/JAI_BINDINGS_GUIDE.md) has the deeper reference, including what was tested and how.

## Before you start

You need [Jacket](https://github.com/matteopolak/jacket) 0.44.0, a C compiler, and `llvm-nm` for the generator. Consumers of your binding will need only Jacket and a linker.

Two facts shape everything below:

- **Jacket can't compile C.** So each binding ships prebuilt static archives, one per platform.
- **Jacket's link line can't order dependent archives.** So each platform gets exactly one merged archive.

Bind a C API. If the library only has a C++ one, write a small `extern "C"` shim and bind that: the generator can't get through headers that pull in the STL.

## 1. Lay out the folder

```
mylib/
├── README.md
├── jacket.toml
├── mylib/                  the module people import
│   ├── module.jai          the API you write by hand
│   ├── c.jai               generated, never edited
│   ├── link.jai            picks the archive for each platform
│   ├── lib/<platform>/     libmylib.a, or mylib.lib on Windows
│   └── tests/
├── examples/hello.jai
├── tools/
│   ├── build_libs.jai      builds the archive for this machine
│   └── generate.jai        regenerates c.jai
└── vendor/include/         pinned copies of the headers
```

`jacket.toml`:

```toml
[project]
entry = "examples/hello.jai"
import-path = ["."]

[test]
paths = ["mylib"]
```

The platforms are `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`.

## 2. Build the archive

Write `tools/build_libs.jai`, using the helpers in [tools/build_common.jai](tools/build_common.jai). It must do nothing when the archive already exists, rebuild on `-- force`, and have a working path for all five platforms, even those you can't run yourself.

```jai
#load "../../tools/build_common.jai";

URL    :: "https://example.com/mylib-1.2.3.zip";
SHA256 :: "<sha-256 of that file>";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "mylib.lib"; else name := "libmylib.a";
    output := tprint("mylib/lib/%/%", host_platform(), name);
    if file_exists(output) && !wants_force() return;

    fetch_and_unpack(URL, SHA256, ".build/mylib.zip", ".build");
    objects := compile_c(string.[".build/mylib-1.2.3/mylib.c"], ".build/obj", .[]);
    archive_objects(objects, output);
}
```

Run it with `jaic tools/build_libs.jai -interp`, then:

- **Glibc:** check `nm -u` on the archive for new symbols such as `__isoc23_*`. CI builds on the oldest Ubuntu runner for this reason. Locally, `zig cc -target x86_64-linux-gnu.2.28` gives a low floor.
- **Windows:** output must be linkable by MSVC, built with `/MD`.
- **C++ libraries:** Jacket never adds a C++ runtime to the link, and two archives that each embed one can clash. Prefer containing it, as `sherpa-onnx/tools/build_libs.jai` does: `ld -r` everything into one object with the runtime, then `objcopy --keep-global-symbols` so only the C API stays visible. On macOS, link the system libc++.
- **Dependencies:** merge them all into the one archive (`ar -M` on Linux, `libtool -static` on macOS, `lib.exe` on Windows).
- **Size:** commit archives up to about 20 MB. For larger ones, gitignore `mylib/lib/` and add `tools/fetch.jai`, which calls `fetch_prebuilt` and checks downloads against `tools/prebuilts.sha256`.

Always test the script from a fresh clone. Leftover files hide bugs: a `get_absolute_path` call that returns an empty string for a folder that doesn't exist yet got past every local run this way.

## 3. Choose the archive for each platform

`mylib/link.jai`, with paths relative to the file:

```jai
#if OS == .LINUX && CPU == .X64        mylib_lib :: #library,no_dll "lib/linux-x64/libmylib";
else #if OS == .LINUX && CPU == .ARM64 mylib_lib :: #library,no_dll "lib/linux-arm64/libmylib";
else #if OS == .MACOS && CPU == .ARM64 mylib_lib :: #library,no_dll "lib/macos-arm64/libmylib";
else #if OS == .MACOS && CPU == .X64   mylib_lib :: #library,no_dll "lib/macos-x64/libmylib";
else #if OS == .WINDOWS && CPU == .X64 mylib_lib :: #library,no_dll "lib/windows-x64/mylib";
else #assert(false, "mylib: no prebuilt library for this OS and CPU");
```

System libraries the archive needs go here too, as `#system_library,link_always "pthread";`. A library name must be a string literal, which is why this is an `#if` chain.

## 4. Generate the raw declarations

`tools/generate.jai`:

```jai
#import "Basic";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    // Keep the path in the name: a bare name can silently match a system library of the same name.
    array_add(*o.libraries, .{filename = "mylib/lib/linux-x64/libmylib", identifier = "mylib_lib"});
    o.generate_library_declarations = false;   // link.jai owns the #library lines
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/mylib.h");
    array_add(*o.strip_prefixes, "mylib_");
    array_add(*o.strip_prefixes, "MYLIB_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "mylib/c.jai") exit(1);
}
```

Run it with `jaic tools/generate.jai -interp`. Calling it from `#run` fails in 0.44.0. Then read the output, because the generator has known problems:

| Problem | What to do |
|---|---|
| `extern` globals lose `#elsewhere`, so they silently read 0 | Search for them, and fix with a visitor: set `decl.foreign_name` and `decl.library` |
| Function-like macros are dropped (`SQLITE_TRANSIENT`, `AVERROR`) | Write them by hand in `module.jai` |
| Parameters named after keywords, such as `context`, don't compile | Post-process the generated text |
| `#assert`s for nested structs don't compile | Set `generate_compile_time_struct_checks = false` |
| `long` and `wchar_t` differ on Windows | Generate per platform or patch those fields, with Windows-only layout asserts |
| Headers under `/usr/include` are treated as system headers and omitted | Vendor the headers |
| `va_list` functions are stripped | Wrap in C, or use a `*void` parameter in callbacks and test on each platform |

## 5. Write the API

This is what makes it a binding worth using. `module.jai` loads the generated code privately and exposes a Jai API:

```jai
#import "Basic";
C :: #import,file "c.jai";

Thing :: struct { handle: *C.thing; }

open :: (path: string) -> Thing, error: string {
    handle: *C.thing;
    code := C.open(temp_c_string(path), *handle);
    if code != 0 return .{}, to_string(C.strerror(code));
    return .{handle}, "";
}

close :: (thing: *Thing) {
    if thing.handle C.close(thing.handle);
    thing.handle = null;
}
```

Aim for what a good C++ wrapper gives its users:

- **Strings and slices:** take `string` and `[] T`, and do the C conversion inside. Say who owns anything you return.
- **Errors as values:** multiple returns with the error last and a readable message, so callers never compare C integers.
- **Cleanup that suits `defer`:** `close(*thing)` is safe to call twice.
- **Overloads and polymorphism:** `bind(stmt, 1, value)` for any type, `column(stmt, 0, string)`.
- **`for` over things:** `for row: rows(*query)`, using `for_expansion`. It needs a plain `#import`, so keep your public names safe to import plainly, and leave raw names in `C`.
- **Callbacks:** take a Jai procedure with typed user data, and hide the `#c_call` trampoline. A callback running on a thread C created needs a fresh `#Context`, which has no temporary storage until you give it some.

## 6. Test and demonstrate

Tests go in `mylib/tests/` and run with `jacket test`:

```jai
#import "Basic";
#import "Extensions/Testing";
#import "mylib";

opens_and_closes :: (t: *Test) {
    thing, error := open("x");
    expect_equal(error, "");
    close(*thing);
} @test
```

- Check real behavior against values you know independently: upstream's test vectors are best, and independent tools come next.
- Cover error paths, not only success.
- Don't use the network or commit media. Generate data in the test, and have anything needing a large download skip itself with a clear message.

Add `examples/hello.jai`, which must run with no arguments or downloads, and examples for each main use. Examples write their output to a gitignored location.

## 7. Write the README

Quick start first, with a program someone can paste. Then what you need, the API, how to regenerate, and the wrapped library's license. Only claim what has been run: list which platforms ran and which were only compile-checked.

## 8. Add it to the repository

1. Add an entry to `BINDINGS` in [build.jai](build.jai), with its run and compile-only examples.
2. Add `.github/workflows/mylib.yml`, modelled on [blake3.yml](.github/workflows/blake3.yml).
3. Use it in [integration/all_bindings.jai](integration/all_bindings.jai) and [demo/demo.jai](demo/demo.jai), which catch symbol clashes.
4. Add it to the table in [README.md](README.md).
5. Publish archives by running the `publish-prebuilts` workflow.

## 9. Check it

On your machine:

```sh
jaic build.jai -interp -- libs mylib
jaic build.jai -interp -- test mylib
jaic build.jai -interp -- examples mylib
jaic build.jai -interp -- integration
ldd mylib/examples/hello.bin     # on Linux: no sign of the library or its dependencies
```

Compile-check other platforms, from inside `mylib/`:

```sh
jaic examples/hello.jai -import_dir . -check -os windows
jaic examples/hello.jai -import_dir . -check -target aarch64-apple-darwin
jaic examples/hello.jai -import_dir . -check -target x86_64-apple-darwin
```

To run arm64 for real on x64 Linux, cross-build the archive with `zig cc -target aarch64-linux-gnu.2.28`, link with `-target aarch64-unknown-linux-gnu` after `jacket toolchain add aarch64-unknown-linux-gnu`, and run it under `qemu-aarch64 -L <sysroot>`.

A compile-check proves little about linking or ABI. A platform only counts as working once CI has run it there.

## Traps in the language

| Trap | Instead |
|---|---|
| `#foreign_library` is rejected | `#library` |
| `alloc_string` and `NewArray` take no allocator | `talloc`, or `push_allocator` |
| `slice` isn't found | `#import "String"` |
| `cast(T) a << n` shifts before casting | `(cast(T) a) << n` |
| `cast([] u8) floats` keeps the element count | Set `.data` and `.count` yourself |
| A bare float literal in `..Any` arrives as `float32` | Pass a typed `float64` |
| `-interp` and `#run` can't call static libraries | Use native builds for tests |
| `-interp` starts in the main file's folder | Use `#filepath`, which ends in `/` |
| `extract()` is unsupported on Windows | Use `fetch_and_unpack`, which writes entries itself |
