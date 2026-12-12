# Maintaining staffpad-timestretch

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [ports/staffpad-timestretch in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/ports/staffpad-timestretch). Packages leave out `tools/` and `tests/`.

`jacket test`, from this folder, runs the tests. They need no C++ and no network.

## Comparing with Audacity

You need a clone of Audacity at the tag `Audacity-3.7.9` and a C++ compiler. `tools/oracle` builds its C++ by itself, once with its own math functions and once with `libm_shim.c`, which gives it the same `sin`, `cos`, `atan2` and `exp2` as `math.jai`.

| Command | What it does |
|---|---|
| `jaic tools/oracle/build.jai -interp -- AUDACITY_CHECKOUT ORACLE_DIR` | Builds the C++ |
| `jaic tools/compare.jai -import_dir .. -o -exe .build/compare && .build/compare ORACLE_DIR WORK_DIR` | Prints the comparison for every case |
| `jaic tools/make_golden.jai -import_dir .. -exe .build/make_golden && .build/make_golden ORACLE_DIR WORK_DIR` | Writes the values that the tests compare with |
| `tools/bench.jai` | Measures the speed |

[AGREEMENT.md](AGREEMENT.md) has the results.

## Keep the GPL apart

No other library, and neither `tests/integration/all_bindings.jai` nor `tests/demo/demo.jai`, may import this module. That's also why the plugin is inside this folder.
