# Maintaining sodium

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/sodium in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sodium). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests. They need no network or files | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc`, `ar`, `ld`, `objcopy`, `nm` and `readelf` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/sodium.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |

To build for ARM64 Linux elsewhere, put a `cc` and `ar` for it first on the `PATH`, such as `zig cc -target aarch64-linux-gnu.2.28`, and run:

```sh
jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm readelf=llvm-readelf
```

## How it's built

`tools/build_libs.jai` replaces libsodium's autotools and MSVC projects. It downloads the release and checks its SHA-256, which is that of a file whose minisign signature was checked with libsodium's published key. It compiles every C file with the settings of upstream's `build.zig`, or of `builds/msvc` on Windows, and stops if the number of files isn't 1.0.22's.

- **Names:** on Linux and macOS, only names that begin with `crypto_`, `randombytes_`, `sodium_` and `_sodium_` are global, which the build checks. So libsodium's BLAKE2, Argon2 and Curve25519 can't meet another library's.
- **Sizes and glibc:** the archives have 0.5 to 1.1 MB. Those for Linux are built on Ubuntu 22.04 and need nothing newer than its glibc. Before glibc 2.34, programs also need libpthread. The shared library needs glibc 2.25.
- **Linux:** the build also checks that the result doesn't ask for an executable stack.
- **Windows:** it's built for the `/MD` C runtime. Random numbers come from `advapi32.dll`.
- **The generator** points two `extern` globals (`randombytes_sysrandom_implementation`, `randombytes_internal_implementation`) at the archive, and fails if their number changes.

### How it picks its fast code

libsodium asks the processor what it has when it starts, and chooses the best code for each job. So the archive runs on any x64 or ARM64 processor.

| Processor | Code in the archive |
|---|---|
| x64 | SSE2, SSSE3, SSE4.1, AVX2 and AVX-512F for BLAKE2b, Argon2, ChaCha20, Salsa20 and Poly1305, AES-NI and PCLMUL for AES-GCM and AEGIS |
| x64, not on Windows | Assembly for X25519 and Salsa20. MSVC can't assemble it, as in upstream's own build |
| ARM64 | The ARM Crypto extensions |

- **A build without the fast code would pass every other test.** So `tests/dispatch.jai` times ChaCha20 against the plain and the SIMD versions on x64, and fails unless it's as fast as SIMD. On both, AES-GCM must be offered exactly when the processor has AES instructions, and give NIST's answer.
- **`HAVE_GETAUXVAL`** is missing in upstream's `build.zig`, and ARM64 Linux then doesn't see the ARM Crypto extensions. This build defines it, as autotools would.

## How it was checked

| What | Compared with |
|---|---|
| ChaCha20-Poly1305 | RFC 8439, section 2.8.2 |
| XChaCha20-Poly1305 | draft-irtf-cfrg-xchacha-03, appendix A.3.1 |
| X25519 | RFC 7748, section 6.1 |
| Ed25519 | RFC 8032, tests 1 to 3 |
| BLAKE2b | RFC 7693, appendix A, and the reference's values for no input and with a key |
| secretbox and box | NaCl's own tests, as libsodium has them |
| Base64 | RFC 4648 |
| AES-256-GCM, where the processor has AES | NIST's test case |
| Argon2id, key derivation, key exchange from seeds | libsodium's expected output, and a hash by Argon2's reference program |

- **RFC 9106's Argon2id values aren't checked.** They use inputs that libsodium's Argon2id doesn't take.
- **Authentication:** for secretbox, both AEADs, box and sealed box, every bit of the first byte and one of every other byte is changed, and each change must be refused. So must wrong keys, nonces, senders, recipients and additional data, and ciphertexts that are longer or shorter. A signature must fail for every changed byte. A stream must refuse pieces that are moved, repeated or changed, and those after the end.
- **`constant_time_equal`** is checked on equal inputs, a difference at each of 64 places, and other lengths.
- **Guarded memory:** its fill, each protection, and refusals. **That `sodium_free` wipes it can't be seen,** as the memory is gone straight after, so that test is skipped and says why. The wiping that can be seen is checked.

One program links this with every other binding in the repository, without clashes.
