# Maintaining lv2

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/lv2 in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/lv2). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder, in this order after changing the headers.

| Command | What it does | Needs |
|---|---|---|
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` | libclang |
| `jaic tools/make_abi_check.jai -interp` | Writes `tests/abi/abi_dump.c` and `tests/abi/dump.jai` | |
| `jaic tools/check_abi.jai -interp -- write` | Writes `tests/abi/reference.txt`. Without `write`, it compares | `cc`, or MSVC |
| `jacket test` | Runs the tests | Jacket and a linker |

## The headers

`vendor/include/lv2` is the folder `include/lv2` of [lv2/lv2](https://github.com/lv2/lv2) at the tag `v1.18.10`, commit `0bcde338db1c63bbc503b4d1f6d7b55ed43154af`, unchanged. `all.h` beside it was written here, and includes the 23 headers with types. Each of the 30 headers says `SPDX-License-Identifier: ISC`.

## The generator

`tools/generate.jai` says what it corrects, and fails if any of it is left:

- The generator drops URIs that join macros, so all 436 are written from the headers' text. The 23 that it did give are compared with those.
- Prototypes and inline helpers are removed.
- The log's procedures with variable arguments become `*void`.

There's no `#pragma pack`, `long` or `wchar_t` in the headers, and `size_t` has 64 bits on every platform here, so every struct is the same on all five.

## How it was checked

- **The ABI check:** `tests/abi/abi_dump.c` prints a C compiler's view of the headers in 764 lines: 48 structs with their fields, the sizes of 27 types, 9 enums with all their values, 4 numbers and 436 URIs. The binding must print the same. The reference is GCC's on Linux x64. Clang's was the same, line for line, and so were Zig's for ARM64 Linux (in QEMU) and x64 Windows (in Wine). In CI, each platform's own compiler builds it again, MSVC among them. A few lines are also checked against values known without the headers.
- **Atoms:** a sequence of two events against its bytes by hand, with zeros as padding and nothing written past it. Also sequences read back, full ones, an event that claims too much, features, MIDI types and padding.
- **What the ABI check can't see:** the parameters of procedures, which have no size or offset in C.
