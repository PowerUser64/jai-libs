# Maintaining ffmpeg

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/ffmpeg in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/ffmpeg). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source. Add `jobs=10` for `make -j10`. On linux-x64 it also refreshes `vendor/` |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, 13 MB, on Linux. It needs Zig, or `cc` with `-- local`, for this machine only |

| Platform | What building needs |
|---|---|
| Linux | `bash`, `make`, a C compiler, `meson`, `ninja`, `pkg-config`, and `nasm` on x64 |
| macOS | Xcode Command Line Tools, `meson`, `ninja`, `pkg-config`, and `nasm` on x64 |
| Windows | A Visual Studio prompt, and MSYS2 at `C:/msys64` (or `-- msys2=<dir>`) with `pacman -S make diffutils pkgconf mingw-w64-x86_64-nasm`, and `pip install meson ninja` |

`.github/actions/setup/action.yml` installs them in CI.

## How it's built

`tools/build_libs.jai` compiles zlib, runs dav1d's meson and FFmpeg's `./configure` and `make`, and makes one archive of the three. The archives have 16 to 35 MB.

- **Linux:** the published archives are built with `cc` on Ubuntu 22.04, and link with glibc 2.28 and later. 2.27 lacks `fcntl64`. They also name `stat64`, `fstat64` and `lstat64`, which `libc.so.6` has only since 2.33, but before that they're in `libc_nonshared.a`, which every link gets. `-- zig` and `-- zig-arm64` build for 2.28 on any machine. Releases after 9.1-2 need nothing from libgcc on x64, which the official Jai compiler doesn't link: FFmpeg's own 128-bit arithmetic is used, and the script checks it.
- **Windows:** it's built with `--toolchain=msvc` and `/MD`.
- **zlib's names** are all `ffmpeg_z_...`, so it can't clash with another zlib or be replaced by one. The script edits the unpacked `zconf.h` for that, and fails if the archive defines an ordinary zlib name.
- **dav1d's names** aren't changed: 2,132 global `dav1d_...` would clash with another dav1d in the same program. No other library here has one.
- **It fails** if `CONFIG_GPL`, `CONFIG_NONFREE` or `CONFIG_VERSION3` are on, if PNG, HLS or dav1d are missing, or if the archive has no dav1d assembly. That's on for all five platforms.
- **`c/c_extra.jai`** has what's written by hand: macros that look like functions, `ptrdiff_t`, and functions with a `va_list`.
- **C's `long`** is once in the public headers, in `AVIOContext`, and changes its layout on Windows. `generate.jai` corrects that and adds checks.

The AV1 clips in `tests/data/` were generated. Its README says how, and where the expected hashes come from.
