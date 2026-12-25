# Changes to llama

Only what can break a program, newest first. Versions are those of the packages.

## b12359-1

In the raw C API:

- `C.LLAMA_DEFAULT_SEED` is a `u32`, as in C, and was a plain number. **Arithmetic with it wraps at 32 bits,** so `C.LLAMA_DEFAULT_SEED + 1` is 0. Write `(cast(int) C.LLAMA_DEFAULT_SEED) + 1`.
- `C.ggml_tensor.ggml_backend_buffer` is `C.ggml_backend_buffer`, as in C.
