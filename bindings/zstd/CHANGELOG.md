# Changes to zstd

Only what can break a program, newest first. Versions are those of the packages.

## After 1.6.0-1

In the raw C API, `zstd/c`:

- `C.ZSTD_EndDirective.continue` is now `._continue`, as `continue` is a reserved word. `.ZSTD_e_continue` works as before.
- `C.ZSTD_MAGICNUMBER`, `C.ZSTD_MAGIC_DICTIONARY` and `C.ZSTD_MAGIC_SKIPPABLE_MASK` are `u32`, as in C. **Arithmetic with them wraps at 32 bits, without an error.** Write `(cast(int) C.ZSTD_MAGICNUMBER) << 8`, and `~cast(int) C.ZSTD_MAGIC_SKIPPABLE_MASK` for a 64-bit mask.
- `C.ZSTD_HASHLOG_MAX` and `C.ZSTD_LDM_HASHLOG_MAX` are `s32`, as in C. They need a cast to go into a `u32`, and **shifting them can overflow:** write `(cast(int) C.ZSTD_HASHLOG_MAX) << 30`.
- Other constants, such as `C.ZSTD_WINDOWLOG_MAX`, no longer have the type `s32`. To pass one to an `s32` parameter through a variable, write `x: s32 = C.ZSTD_WINDOWLOG_MAX;`.
- Experimental parameters, such as `C.ZSTD_c_format`, need no cast.
- `C.ZSTD_STATIC_LINKING_ONLY` and `C.ZDICT_STATIC_LINKING_ONLY` are gone. The advanced API is always there.
