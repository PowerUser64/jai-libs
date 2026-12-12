# Changes to sodium

Only what can break a program, newest first. Versions are those of the packages.

## 1.0.22-2

In the raw C API, `sodium/c`:

- The limits `C.crypto_pwhash_PASSWD_MAX` and `C.crypto_pwhash_OPSLIMIT_MAX`, their `argon2i` and `argon2id` versions, and `C.crypto_pwhash_scryptsalsa208sha256_OPSLIMIT_MAX` are `u32`, as in C. They were plain numbers. **Arithmetic with them wraps at 32 bits, without an error:** `C.crypto_pwhash_PASSWD_MAX + 1` is 0. Write `(cast(int) C.crypto_pwhash_PASSWD_MAX) + 1`.
- `C._sodium_alloc_init` and `C._sodium_runtime_get_cpu_features` are gone. They're internal, and `sodium_init` does their work. `C.sodium_runtime_has_avx2` and the others like it say what the processor has.
