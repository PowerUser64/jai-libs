# Maintaining box2d

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/box2d in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/box2d). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt with `/std:c17` on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/box2d/box2d.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

`tools/build_libs.jai` replaces upstream's CMake. It downloads the release, checks its SHA-256, and compiles the sources. Its top says how to build for another platform.

- **The same results everywhere:** as upstream's build, it's in single precision and without fused multiply-adds (`-ffp-contract=off`, `/fp:precise`). `make_rot` and `angle` use Box2D's own sine, cosine and arctangent, which are within 0.002.
- **SIMD:** SSE2 on x64 and NEON on ARM64. One file, the eight-wide contact solver, is compiled for AVX2, and Box2D uses it only if the processor has that.
- **Assertions:** Box2D's own are off, as in upstream's release builds, so this module checks IDs itself. Box2D's checks of input are on, and their message becomes the error.
- **Linux:** built on Ubuntu 22.04, which sets the glibc that's needed. Before glibc 2.34, programs also need libpthread. On linux-x64, packages after 3.2.0-1 also link without libgcc, as the official Jai compiler links: that archive has its own `__popcountdi2`.
- **The generator** turns `b2Vec2` into `Vector2`, gives `b2_lengthUnitsPerMeter` its `#elsewhere`, and renames callback parameters called `context`.
- **A difference from upstream:** `b2World_CollideMover` gives points in the shape's body frame, though its header says the query's. This module converts them to the world's.

## How it was checked

| What | Compared with |
|---|---|
| 80 hinged boxes that fall and go to sleep: upstream's own test that platforms agree. With 1, 2, 3, 4 and 8 threads, and with SSE2 in place of AVX2 | The hash that upstream publishes, `0x465F3DF4` at step 299 |
| A pile of 300 bodies with AVX2 and with SSE2 | Each other, at every step |
| Free fall, at every step and for several sub-steps | x = x0 + g h² m (m + 1) / 2 |
| A box at rest | 0.5 m, within 0.005 m, and asleep |
| A pendulum | T = 2π √(L / g), corrected for its size and swing, within 0.2% |
| Ray casts, overlaps, shape casts, the character mover | Geometry worked out by hand, within Box2D's tolerances |
| Contact and sensor events | The moments that the formula for free fall gives |
| All joints that can be calculated | Lengths, limits, speeds and forces |
| Explosions | Box2D's formula, at four distances |
| Snapshots | The same state, bit for bit, and the same steps after it |
| Debug drawing | Each shape reaches its own procedure |
| The wrapper | Zero values, closing twice, old IDs, every error, 128 worlds and then an error, callbacks that try to change the world, and Box2D's defaults, field by field |

One program links this with every other binding in the repository, without clashes. All of Box2D's global names begin with `b2`.
