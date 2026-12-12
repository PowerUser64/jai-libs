# Maintaining vst3

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/vst3 in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/vst3). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder, in this order after changing the header.

| Command | What it does | Needs |
|---|---|---|
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` | libclang and a C compiler |
| `jaic tools/make_abi_check.jai -interp` | Writes `tests/abi/abi_dump.c` and `tests/abi/dump.jai` | |
| `jaic tools/check_abi.jai -interp -- write` | Writes `tests/abi/reference-unix.txt`, or `reference-windows.txt` on Windows. Without `write`, it compares | `cc`, or MSVC |
| `jacket test` | Runs the tests | Jacket and a linker |

`reference-windows.txt` can also be made with `zig cc -target x86_64-windows-gnu -std=c11` and Wine.

## The header

| What | Value |
|---|---|
| File | `vendor/include/vst3_c_api.h`, from steinbergmedia/vst3_c_api |
| Commit | `93a116f7c6c52a317ec3aaee9b13789068b5234e`, tag `v3.8.1_build_84` |
| SHA-256 | `9f2069dea71abdd49b4b3233e90c7c485f682d1130f8bfa4c51d9fbe26797b6b` |

It has no `#pragma pack`, `long` or `wchar_t`, so every struct has its natural layout and is the same on all five platforms. Only IDs and results differ. `__stdcall` does nothing on x64. `tools/generate.jai` says what it changes in the generator's output.

## How it was checked

- **The ABI check:** `tests/abi/abi_dump.c` prints a C compiler's view of the header in 2,100 lines: 177 structs and tables with their fields, the sizes of 63 types, 255 numbers, 254 enum values, 67 interface IDs and 609 texts. The binding must print the same. The references are GCC's output on Linux x64 and that of a Windows build by Zig, run in Wine. Clang's was the same as GCC's, and so was Zig's for ARM64 Linux, in QEMU. In CI, each platform's own compiler builds it again, MSVC among them. A few lines are also checked against values known without the header.
- **Tables:** `Vst3_Methods` is built for each of the 67, and must match it field by field, except for `this`.
- **COM's rules:** an object with two interfaces, called only through its tables. `queryInterface` must find each interface from either one, return the same `FUnknown` pointer from both, count each success, and clear the result for an interface that isn't there. The object must be destroyed at the last `release`, and not before. `vtable` must refuse a missing method.
- **IDs and text:** known IDs as text and as bytes on each platform, malformed text, null pointers, UTF-16 by hand, cuts that would split a pair, and invalid UTF-8.
- **What the ABI check can't see:** the parameters of the tables' procedures, which have no size or offset in C.
