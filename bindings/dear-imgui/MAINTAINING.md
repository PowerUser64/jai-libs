# Maintaining dear-imgui

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/dear-imgui in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/dear-imgui). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests of the core and the software renderer | Jacket and a linker |
| `cd app && xvfb-run -a jacket test` | Runs the tests with a window, on Linux | libX11, libGL and their development files, and Xvfb |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` with C++, `ld`, `objcopy`, `nm` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` and `enums.jai` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `python3 -I tools/oracle/make_golden.py` | Writes `tests/golden/draw_data.golden` and `layouts.txt` | Linux, `g++`, and the archive built from source |
| `python3 -I tools/oracle/make_golden.py check` | Says whether they'd be the same, and runs the C++ side with AddressSanitizer, UndefinedBehaviorSanitizer and ThreadSanitizer | The same, and `clang++` |
| `IMGUI_WRITE_PICTURES=1 jacket test looks_as_stored` | Writes `tests/golden/widgets.ppm`. Look at it before you commit it | |

## How it's built

`tools/build_libs.jai` downloads Dear ImGui's release `v1.93.1-docking` and dear_bindings' output for it, and checks both against a SHA-256. It needs neither CMake nor Python.

- **The docking version** is the main one with more. Docking is off until a program asks for it. The structs of the two differ, so going back would break programs that use the raw API.
- **dear_bindings** publishes its output, in two variants. This is the one without extra functions for default arguments, as the Jai side has the defaults.
- **[imconfig.h](vendor/include/imconfig.h)** is the configuration, in place of upstream's. The archive, the generator and the C++ programs in `tools/oracle/` read the same file. Some of it changes struct layouts, and `create_imgui` compares the sizes of 20 structs with the archive's.
- **No C++ runtime:** without exceptions, RTTI and thread-safe statics, Dear ImGui needs only the C library. The script fails if that changes, or if something in it starts programs.
- **Names:** on Linux and macOS, only the C API can be seen from outside, so other copies of Dear ImGui and stb_truetype in a program don't clash. Windows has no such step, and a program there can't link the compiler's `ImGui` as well.
- **A current interface for each thread:** the current context is a variable for each thread, as upstream describes. Four lines of `imgui_draw.cpp` are changed as they're copied, since they're variables that threads would share. `tools/imgui_shim.cpp` fills two tables before there are threads. Dear ImGui's demo keeps its state in variables for the whole program.
- **The variable for each thread** uses the "initial-exec" model on Linux, which needs no call of `__tls_get_addr`. It takes 40 bytes of the space that a program has for shared libraries that it opens later.
- **What upstream's checks do:** a failed `IM_ASSERT` calls a Jai procedure, which asserts, and then `abort()`. It never returns. What Dear ImGui can repair (`IM_ASSERT_USER_ERROR`) goes to another, which may return.

## A new version

1. Change `VERSION`, the two URLs and the two checksums in `tools/build_libs.jai`, and build.
2. Run the generator. If Dear ImGui has new flags or members, read the diff of `enums.jai`. If it has renamed some, the generator or the compiler says so.
3. Read upstream's "Breaking Changes" for what the wrappers do by themselves: `combo` and `list_box` are made of smaller parts here, as upstream's are.
4. Write the golden files again, and look at the picture.

## How it was checked

- **Against C++:** `tools/oracle/oracle.cpp` and `tests/draw_data.jai` make the same interface and click and type the same, for 60 frames. All vertices, indices, rectangles and textures must be equal, and so must the values. It's exact on linux-x64, on any processor, and CI's `oracle` job checks that C++ writes the same file on its runner. On other platforms the last frame is compared with a little room, as other C libraries' sines may differ in the last bit.
- **The same vertices on every processor:** upstream normalizes edges with the SSE instruction RSQRTSS, whose last bits differ between Intel and AMD. Golden files made on an AMD Ryzen failed on an Intel Xeon in all 60 frames, in 61 vertices of the last: the same program, archive, glibc and C++ compiler on the other machine gave the other result, and with all of glibc's float functions replaced nothing changed. `IMGUI_DISABLE_SSE` in imconfig.h makes it `1/sqrtf`, as on ARM64, and `tools/imgui_shim.cpp` doesn't compile without it.
- **Layouts:** `tests/golden/layouts.txt` has the sizes of 42 structs and the places of 530 members from a C++ compiler reading `imgui.h`. The templates and bit-fields are left out.
- **The software renderer:** triangles whose pixels are known, half transparent triangles with common edges in 2,000 random shapes, where each pixel must be drawn once, blending against plain arithmetic for all alphas, rectangles and canvases with guarded memory around them, corners that are infinite or not numbers, pictures at their own and double size, and letters that come late or make Dear ImGui change its texture.
- **The window:** what the X server shows is compared with the software renderer, while the texture changes in each frame. Clicks, keys, the wheel and the clipboard come from the X server.
- **Threads:** six threads make, use and close interfaces at the same time, and each must look as it does alone.
- **Failed checks** are tried in a child process.
- **Mutations:** 64 changes, each of which breaks one thing, were tried on linux-x64 in copies of the library. The tests notice all of them now. Those that they didn't notice at first led to new tests, or showed that a line wasn't needed. An independent check found 9 more that went unnoticed (vertex offsets, the time of a frame, the Super key, textures still in use, list heights, and in `app` Enter, F-keys, the sideways wheel and Super), and each has a test now.
- **List heights:** `tools/oracle/list_box.cpp` gives the heights of C++'s ListBox that a test compares with.
- **By hand,** on linux-x64: a program that imports the compiler's `ImGui` and this library and uses both.
