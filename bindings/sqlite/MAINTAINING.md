# Maintaining sqlite

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/sqlite in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sqlite). Packages leave out `tools/` and `tests/`.

## Upgrading and building

Run these from this folder. They need Jacket's release toolchain and a C compiler, and the generator also libclang, `llvm-nm` and the archive in `lib/`. `jacket test` runs the tests.

```sh
jaic tools/build_libs.jai -interp     # fetch the pinned zip, build lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp       # regenerate c/module.jai from the header
jaic tools/make_shared.jai -interp    # rebuild the Linux shared library beside the archive, for #run
```

`build_libs` does nothing if the archive exists; add `-- force` to rebuild. No upstream build system is involved: it runs the C compiler on the amalgamation directly. On Windows, run them from a Visual Studio developer prompt.

The published archives are built by `publish-prebuilts`, on Ubuntu 22.04 for Linux. The shared library for `#run` is made with `zig cc`, for glibc 2.28. To cross-build an archive with zig:

```sh
jaic tools/build_libs.jai -interp -- force zig=linux-x64     # or linux-arm64, macos-arm64, macos-x64
```

To upgrade, change `VERSION`, `URL`, `SHA256` and `FOLDER` in `tools/build_libs.jai`, rebuild every platform, regenerate, and update the version in the tests. Re-pin vec1 at the same time: `VEC1_COMMIT` and `VEC1_SHA256` (`sha256sum` of `ext/vec1/vec1.c` at that commit), and check that `__STRICT_ANSI__` is still the only guard around `rdtscp` in `vec1HardwareTimer`. The vec1 tests check `vec1_info()` against the version.

`tools/vec1/` holds three small wrappers that include `vec1.c`: they give the x64 objects different names, and `vec1_scalar.c` replaces vec1's use of `__builtin_cpu_supports`, which needs `__cpu_model` from libgcc or compiler-rt at link time, with a direct `cpuid` check.

## vec1's code for each processor

vec1 picks AVX2 code at run time on an x64 processor that has it, and scalar code otherwise: a test fails if it picks scalar code on one with AVX2. On ARM64 it uses NEON.

vec1's x64 code is built twice, once with AVX2 and FMA, and the entry point checks the CPU itself (`cpuid`, and that the OS saves the AVX registers), so it needs nothing from the compiler's runtime. With MSVC, vec1's own check uses the `__cpuid` intrinsics.

## How SQLite is built

The pinned amalgamation, with these options:

| Option | Why |
|---|---|
| `SQLITE_THREADSAFE=1` | SQLite's default. A connection may be shared between threads |
| `SQLITE_OMIT_LOAD_EXTENSION` | No `dlopen`. The raw module's `load_extension` is not there |
| `SQLITE_ENABLE_FTS5` | Full-text search |
| `SQLITE_ENABLE_MATH_FUNCTIONS` | `sqrt`, `pow` and friends in SQL |
| `SQLITE_DQS=0` | **Differs from a stock SQLite**: `"x"` is always an identifier, never a mistyped string. SQLite's own recommendation |
| `SQLITE_DEFAULT_WAL_SYNCHRONOUS=1` | The recommended setting for WAL mode; the rollback-journal default is unchanged |
| `SQLITE_ENABLE_API_ARMOR` | Using a closed connection gives `.MISUSE` rather than a crash |
| `HAVE_USLEEP`, `HAVE_LOCALTIME_R`, `HAVE_GMTIME_R`, `HAVE_FDATASYNC` (Linux) | Unix only. Finer busy waits, thread-safe time |

JSON functions are part of SQLite itself since 3.38.

vec1 0.8 comes from SQLite's trunk at commit [`2e92e83`](https://github.com/sqlite/sqlite/commit/2e92e83d024a93c4d430b7fadce45d13c2817a41), `ext/vec1/vec1.c`, checked against its SHA-256, rather than from 3.54.1, whose copy lacks memory-safety fixes. It is compiled with `-O3` (`/O2` with MSVC) and these options:

| Option | Why |
|---|---|
| `VEC1_STATIC` | Built in, not as a loadable extension, which `SQLITE_OMIT_LOAD_EXTENSION` rules out anyway |
| `sqlite3_extension_init=sqlite3_vec1_init` | Every extension's entry point has that generic name |
| `__STRICT_ANSI__` | **Needed**: otherwise its profiling timer executes `rdtscp` unconditionally with GCC and Clang on x64, and the program dies with SIGILL on a CPU without it. MSVC builds never had that code |
| `NDEBUG` | vec1's `assert`s are for its own development |
| `VEC1SIMD=SCALAR`, `VEC1SIMD=AVX2` | x64 only: two objects, `tools/vec1/vec1_scalar.c` and `vec1_avx2.c`, the second with `-mavx2 -mfma` (`/arch:AVX2`), chosen at run time |
