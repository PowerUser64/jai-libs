# sodium for Jai

Bindings for [libsodium](https://github.com/jedisct1/libsodium) 1.0.22, the modern, hard-to-misuse cryptography library: authenticated encryption with a shared key or a key pair, encrypted streams, Ed25519 signatures, key exchange, BLAKE2b hashing, Argon2id password hashing, key derivation, secure random numbers, constant-time comparison and guarded memory for secrets. Linked statically, with libsodium's AVX2, AVX-512, SSE and ARM Crypto code chosen at run time for the CPU it's on.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs sodium` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "sodium";

main :: () {
    key := random_bytes(Secretbox_Key);       // [32] u8: a key of the wrong size doesn't compile
    nonce := random_bytes(Secretbox_Nonce);   // never reuse a nonce with the same key
    sealed := secretbox_encrypt("attack at dawn", nonce, key);

    opened, ok := secretbox_decrypt(sealed, nonce, key);
    print("% \"%\"\n", ok, cast(string) opened);   // true "attack at dawn"

    sealed[0] ^= 1;                               // any change is caught
    _, ok = secretbox_decrypt(sealed, nonce, key);
    print("%\n", ok);                             // false
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. && ./examples/hello
jaic examples/encrypt_file.jai -import_dir .. && ./examples/encrypt_file
jaic examples/public_key.jai -import_dir .. && ./examples/public_key
jacket test
```

`hello` encrypts, decrypts, catches a changed byte, signs and hashes. `encrypt_file` encrypts a file in chunks under a password (Argon2id, then secretstream), decrypts it, and refuses a wrong password; it writes `notes.txt` and `notes.txt.enc` beside itself. `public_key` signs, sends a box and a sealed box, and runs a key exchange into an AEAD session. None needs arguments.

## Getting it into a project

1. Copy this folder, `bindings/sodium/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name sodium --module bindings/sodium`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: `cc` on Linux, Xcode Command Line Tools on macOS, MSVC Build Tools on Windows. At run time, only the C library: on Linux libc (and libpthread on glibc before 2.34), on Windows `advapi32.dll` for random numbers, both always present. libsodium is C, so no C++ runtime is involved.

## API

Everything from `#import "sodium"`. The doc comments in [module.jai](module.jai) have the details and runnable examples, and `jacket doc` renders them. There is nothing to initialize: the first call runs `sodium_init`, once, safely from any thread.

| What you want | Use |
|---|---|
| Encrypt with a shared key | `secretbox_encrypt(message, nonce, key)`, `secretbox_decrypt(...) -> [] u8, ok` (XSalsa20-Poly1305) |
| The same, with authenticated data in the clear | `xchacha20poly1305_encrypt(message, nonce, key, additional)` and `_decrypt` (recommended), `chacha20poly1305_encrypt` and `_decrypt` (RFC 8439, 12-byte nonce) |
| Encrypt a stream or a file | `open_secretstream_encryptor(key) -> encryptor, header`, `encrypt(*e, chunk, tag)`, `open_secretstream_decryptor(key, header)`, `decrypt(*d, chunk) -> [] u8, tag, ok`, `rekey`, `close` |
| Encrypt to someone's public key | `box_encrypt(message, nonce, recipient_public, sender_secret)`, `box_decrypt(...)`; anonymously: `sealed_box_encrypt(message, recipient_public)`, `sealed_box_decrypt(sealed, recipient_pair)` |
| Sign | `sign(message, secret_key) -> Ed25519_Signature`, `verify(signature, message, public_key) -> bool` |
| Agree session keys | `kx_client_session_keys(client_pair, server_public)`, `kx_server_session_keys(server_pair, client_public)` -> `.receive`, `.transmit` |
| Key pairs | `generate_key_pair(Box_Key_Pair)`, `Ed25519_Key_Pair` or `Kx_Key_Pair`; `key_pair_from_seed(T, seed)`; `box_public_key(secret)` |
| Hash | `blake2b(data) -> [32] u8`, `blake2b(data, key)` for a MAC, `blake2b_into(out, data, key)` for 16 to 64 bytes, `Blake2b_Hasher` with `init`, `update`, `finalize` |
| Store a password | `hash_password(password, .INTERACTIVE) -> string, ok`, `verify_password(stored, password)`, `password_needs_rehash(stored, cost)` |
| A key from a password | `derive_key_from_password(password, salt, length, .MODERATE) -> [] u8, ok` |
| Subkeys from a master key | `derive_subkey(key, id, "8 chars!", length)` |
| Random | `random_bytes(Secretbox_Key)` (any fixed `u8` array type), `random_bytes(count)`, `fill_random(buffer)`, `random_uniform(bound)` |
| Compare and wipe | `constant_time_equal(a, b)`, `is_all_zero(bytes)`, `secure_zero(buffer)`, `secure_zero(*value)` |
| Memory for secrets | `make_guarded_buffer(count) -> Guarded_Buffer, ok`, `protect(*buffer, .READ_ONLY)`, `close(*buffer)` |
| Text | `encode_hex`, `decode_hex`, `encode_base64`, `decode_base64` (constant-time, so fine for keys) |
| About libsodium | `sodium_version()`, `sodium_cpu_features()` |

Things worth knowing:

- **Types.** Keys, nonces, tags and signatures are fixed-size arrays such as `Secretbox_Key :: [32] u8`, so one of the wrong size is a compile error, never a run-time surprise. They are aliases, so a 32-byte key of one kind passes as another of the same size: a `Kx_Session_Key` is a fine `Aead_Key`. Data, such as messages, may be a `string`, a `[] u8`, a `[..] u8` or a fixed `u8` array; anything else is refused at compile time with the procedure's name.
- **Nonces.** Never use one twice with the same key. The 24-byte nonces of secretbox, box and XChaCha20-Poly1305 are safe to choose at random; ChaCha20-Poly1305's 12-byte nonce isn't, for many messages under one key, so count instead. Secretstream and sealed boxes manage their own.
- **Errors.** libsodium mostly reports success or failure, so these return `ok: bool` last, and on failure an empty result with nothing allocated. A failed decryption says nothing about why, by design. Wrong lengths where the type can't fix them (a KDF context that isn't 8 bytes, a BLAKE2b length outside 16 to 64, Argon2id limits below its floor) fail the same way.
- **Streams.** A `Secretstream_Decryptor` refuses messages that were changed, reordered, repeated or dropped, and anything after `.FINAL`. Check `decryptor.finished` when the input ends: if it's false, the stream was cut short.
- **Passwords.** `Password_Cost` is libsodium's presets for Argon2id: `.INTERACTIVE` (64 MiB, 2 passes), `.MODERATE` (256 MiB, 3), `.SENSITIVE` (1 GiB, 4). `Password_Limits` takes custom ones. Hashes are the standard `$argon2id$v=19$...` text, so other Argon2 implementations can check them.
- **Zero values and `close`.** A zero `Blake2b_Hasher` works, as an unkeyed 32-byte hash; `finalize` wipes it. A zero `Secretstream_Encryptor` or `Decryptor`, or a closed one, refuses to work. `close` on those wipes the key and state, and on a `Guarded_Buffer` wipes and releases the pages; all are safe twice and on a zero value.
- **Wiping.** Key pairs and session keys are plain values: `secure_zero(*pair)` when you're done. A guarded buffer is for a secret that lives long: it has guard pages either side, is kept out of swap where the system allows, and can be made read-only or inaccessible between uses. Each costs at least three pages.
- **Memory.** libsodium allocates only Argon2's working memory (`malloc`) and guarded buffers (`mmap`), never from `context.allocator`. Everything this module returns as a slice or string, such as ciphertexts, plaintexts and password hashes, comes from `context.allocator` for you to free, so `,, temp` works on any call.
- **Threads.** Every procedure may be called from any thread. Encryptors, decryptors and hashers are one per thread.
- **Logging.** libsodium prints nothing, and neither does this module.
- **Left out on purpose.** Primitives without authentication (bare ChaCha20, Salsa20), the low-level curve operations, AES-256-GCM (it exists only on CPUs with AES instructions), the older NaCl forms and everything deprecated are in the raw API only. So are AEGIS, SHA-2, HMAC, HKDF, SipHash, ML-KEM and X-Wing, which libsodium 1.0.22 also has.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. The names are libsodium's own, as in its documentation:

```jai
C :: #import "sodium/c";
shared: [32] u8;
C.crypto_scalarmult(shared.data, my_secret.data, their_public.data);
```

**Changed after 1.0.22-1:**

- The limits `C.crypto_pwhash_PASSWD_MAX` and `C.crypto_pwhash_OPSLIMIT_MAX`, their `argon2i` and `argon2id` versions, and `C.crypto_pwhash_scryptsalsa208sha256_OPSLIMIT_MAX` are `u32`, as in C. They were plain numbers. **Arithmetic with them wraps at 32 bits,** so `C.crypto_pwhash_PASSWD_MAX + 1` is 0, without an error: write `(cast(int) C.crypto_pwhash_PASSWD_MAX) + 1`.
- `C._sodium_alloc_init` and `C._sodium_runtime_get_cpu_features` are gone. They're internal to libsodium, and `sodium_init` calls what they did. `C.sodium_runtime_has_avx2` and the others like it say what the CPU has.

### Using it at compile time

With `lib/linux-x64/libsodium.so` in place, which comes with the published archive, compile-time code can hash: `HASH :: #run blake2b("...")` works, and the final program still links the static archive, with no shared library at run time. Without that file, `#run` gives a clear error, and can't silently load a system `libsodium`, which may be another version. `tools/make_shared.jai` makes the file for the host. Only linux-x64 has one.

Randomness is refused at compile time on every platform, whether or not the shared build is there: `random_bytes`, `fill_random`, `random_uniform`, `generate_key_pair`, `sealed_box_encrypt` and `hash_password` stop the compile with a message, because a key, nonce or salt made in `#run` would be built into the executable, the same for every copy. Deterministic operations given a key you supply, such as `key_pair_from_seed`, still run, so don't put a real secret in your source.

## How it picks its fast code

libsodium compiles its SIMD code (SSE2, SSSE3, SSE4.1, AVX2 and AVX-512F for BLAKE2b, Argon2, ChaCha20, Salsa20 and Poly1305; AES-NI and PCLMUL for AES-GCM and AEGIS; the ARM Crypto extensions on arm64) with per-function target attributes, and `sodium_init` asks the CPU what it has and points each primitive at the best code. So the archive runs on any x64 or arm64 CPU, and uses what it finds. On x64 Linux and macOS, the hand-written assembly for X25519 and Salsa20 is in too; MSVC can't assemble it, so Windows uses the C versions, as upstream's own MSVC build does.

A build that left out the fast code would pass every correctness test, so `tests/dispatch.jai` checks that it's there and chosen: on x64 it times libsodium's dispatched ChaCha20 against its portable and AVX2 (or SSSE3) implementations, checks all three agree, and fails unless the dispatched one runs at the SIMD speed; on both CPUs it checks that AES-GCM is offered exactly when the CPU has AES instructions, and then that it gives NIST's answer. Upstream's `build.zig` doesn't define `HAVE_GETAUXVAL`, which leaves arm64 Linux unable to see the ARM Crypto extensions; the build here defines it, as autotools would.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and a source checkout of that time, and in CI on Ubuntu 22.04, on Jacket 0.45.0 too (integration run 48505388574). The dispatch test saw AVX2 chosen locally |
| linux-arm64 | Ran: all tests and examples in CI on Ubuntu 22.04, and locally under qemu, where the dispatch and compile-time tests skip themselves (no x64 ChaCha20 code, no arm64 `.so`) and AES-GCM ran on the ARM Crypto path |
| macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, against archives built there. The compile-time test skips itself |

The archives are 0.5 to 1.1 MB each. The Linux ones were built on Ubuntu 22.04 and need nothing newer than its glibc; the `.so` was linked with Zig for a glibc 2.28 floor, and needs 2.25.

## How it was checked

Everything in `tests/` is self-contained: no network, no files.

- **Published vectors**, through this module's API: RFC 8439 section 2.8.2 (ChaCha20-Poly1305), draft-irtf-cfrg-xchacha-03 appendix A.3.1 (XChaCha20-Poly1305), RFC 7748 section 6.1 (X25519 public keys, and the shared secret through the raw API), RFC 8032 tests 1 to 3 (Ed25519 keys from seeds, signatures, verification), RFC 7693 appendix A (BLAKE2b of "abc") and BLAKE2b's empty-input and keyed known answers from the BLAKE2 reference, NaCl's own secretbox and box tests (as libsodium carries them), RFC 4648 (Base64), and NIST's AES-256-GCM test case where the CPU has AES.
- **libsodium's expected outputs** from `test/default/*.exp`: Argon2id (`pwhash_argon2id`, first vector: a 127-byte password, 5 passes, 7 MB, 155 bytes out), KDF (`kdf`), and seeded key exchange keys (`kx`). The Argon2 reference implementation's encoded hash for "password" and "somesalt" verifies. RFC 9106's Argon2id vector isn't checked: it uses a secret, associated data and four lanes, which libsodium's Argon2id API doesn't take.
- **Authentication**: for secretbox, both AEADs, box and sealed box, every bit of the first byte and a bit of every other byte of the ciphertext and tag is changed in turn, and each change must be refused; so must a wrong key, nonce, sender, recipient or additional data, and truncated or extended ciphertexts. A signature must fail for every single-byte change to the message or the signature, and for another key. Secretstream must refuse reordered, repeated, changed and post-final messages, and show a truncated stream as unfinished, and both sides must rekey together.
- `constant_time_equal` on equal inputs, on inputs differing at each of 64 positions, and on different lengths. Guarded memory: its fill pattern, each protection, release while inaccessible, and refusals. That `sodium_free` wipes a guarded buffer can't be observed, since it unmaps the pages straight after, so that test skips itself and says why; the wiping that can be seen, by `secure_zero`, by `finalize` on a hasher and by `close` on an encryptor, is checked.
- Zero values, a second `close`, refused arguments, the leak check that runs on every test, and `#run`.

Linked with every other binding in this repository in one program on linux-x64, it ran and passed. Only names beginning `crypto_`, `randombytes_`, `sodium_` and `_sodium_` are global in the Linux and macOS archives; the build checks this with `nm`. libsodium's other internal names, such as `blake2b_*`, `argon2_*` and `fe25519_*`, are made local, so they can't meet another library's BLAKE2, Argon2 or Curve25519 code. None of the other bindings' archives defines any of the remaining names.

## Maintainers

`tools/build_libs.jai` replaces libsodium's autotools and MSVC projects. It downloads the release tarball with a pinned SHA-256 (that of a tarball whose minisign signature checked out against libsodium's published key), copies the public headers and license into `vendor/`, and compiles every C file under `src/libsodium` (and the x64 assembly, except on Windows) with `compile_c`, each object in a folder mirroring its source's, with the defines upstream's `build.zig` (Linux and macOS) and `builds/msvc` (Windows, `/MD`) use. On Linux and macOS it merges the objects with `ld -r` and leaves only libsodium's prefixed names global; on Linux it also checks that the result doesn't ask for an executable stack, which GNU `as` would otherwise give it. It does nothing if the archive exists, unless given `-- force`, and stops if the number of source files differs from 1.0.22's.

| Platform | Needs |
|---|---|
| Linux | `cc`, `ar`, `ld`, `objcopy`, `nm`, `readelf` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`) |

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/sodium.h
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux, with zig for a glibc 2.28 floor
```

To cross-build for arm64 Linux, put a `cc` and `ar` for it first on `PATH` (such as `zig cc -target aarch64-linux-gnu.2.28`) and run `jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm readelf=llvm-readelf`.

The headers use no `long` or `wchar_t`, so one generated module fits every platform. The generator points the two `extern` globals (`randombytes_sysrandom_implementation`, `randombytes_internal_implementation`) at the archive, and fails if their number changes.

## License

libsodium is under the **ISC License**, copyright (c) 2013-2026 Frank Denis, as its `LICENSE` file says; a copy is in [vendor/licenses/](vendor/licenses/). SHA-256, SHA-512 and scrypt contain code under the BSD 2-Clause License, by Colin Percival and Alexander Peslyak, whose notices libsodium has only in those files: they're in [vendor/licenses/libsodium-third-party.txt](vendor/licenses/libsodium-third-party.txt). Both licenses are permissive: a program you distribute with this binding linked in should carry both files.
