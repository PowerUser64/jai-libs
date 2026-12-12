# Changes to llvm-faust

Only what can break a program, newest first. Versions are those of the packages.

## 23.1.3-5

On Linux, the archive has GCC's unwinder of its own. If compiled code calls C++ of yours through `jit_define_symbol`, an exception that isn't caught in there ends the program: it can't pass through the compiled code any more.

## 23.1.3-4

In the raw C API, `llvm-faust/c`:

- Parameters that had the name of their own type have another: `ContextRef` is `Context`, and `Linkage`, `UnnamedAddr`, `ChecksumKind` and `CodeModel` have `The` in front. Only calls that name them have to change: `C.SetLinkage(g, Linkage = l)` is `C.SetLinkage(g, TheLinkage = l)`.
- Some enum values print a shorter name: `C.AtomicOrdering.AtomicOrderingAcquire` prints `Acquire`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.
