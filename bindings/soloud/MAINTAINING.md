# Maintaining soloud

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/soloud in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soloud). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests. They need no device. `tests/data/` has three small files of generated noise, for FLAC, MP3 and Ogg |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from the pinned source, and writes `vendor/include` |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from the header. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, under 1 MB, on Linux. It needs Zig, or `cc` with `-- local`, for this machine only. Make it again after each build of the archive |

## How it's built

SoLoud's GENie build isn't used. `tools/build_libs.jai` names the sources, makes its changes to them, and compiles them with `compile_c`.

| Platform | Needs |
|---|---|
| Linux | A C and C++ compiler, `ld`, `objcopy`, `nm` and `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt |

- **The C++ in it,** on Linux and macOS: SoLoud is built with `-fno-exceptions -fno-rtti -fno-threadsafe-statics`, and `tools/soloud_shim.cpp` has `operator new`, `operator delete` and `__cxa_pure_virtual`. So no C++ runtime is linked.
- **Names:** `ld -r` merges everything into one object, in which only the C API stays global. So the dr_wav, dr_mp3, dr_flac, stb_vorbis and miniaudio in it can't clash with others in the same program.
- **Windows** has plain objects over the `/MD` C runtime, which brings the C++ parts.
