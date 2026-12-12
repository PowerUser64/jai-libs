# sodium

Jai bindings for [libsodium](https://github.com/jedisct1/libsodium) 1.0.22, a cryptography library that's made to be hard to misuse: encryption with a shared key or a key pair, encrypted files and streams, signatures, key exchange, hashing, storing passwords, random numbers, and protected memory for secrets.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | ISC, with BSD-2-Clause parts: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.25 or later). libsodium is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "sodium";

main :: () {
    key := random_bytes(Secretbox_Key);
    nonce := random_bytes(Secretbox_Nonce);   // Never use one twice with the same key.
    sealed := secretbox_encrypt("attack at dawn", nonce, key);

    opened, ok := secretbox_decrypt(sealed, nonce, key);
    print("% \"%\"\n", ok, cast(string) opened);   // true "attack at dawn"

    sealed[0] ^= 1;                                // Any change is noticed.
    _, ok = secretbox_decrypt(sealed, nonce, key);
    print("%\n", ok);                              // false
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs sodium` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=sodium&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `sodium/`, or put `sodium/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name sodium --module bindings/sodium --min-release-age 0`, then `jaic modules/sodium/build.jai -interp -- libs sodium`. Then `jacket run`, or compile with `-import_dir modules/sodium/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these, with examples. There's nothing to initialize.

| To | Use |
|---|---|
| Encrypt with a shared key | `secretbox_encrypt(message, nonce, key)`, `secretbox_decrypt(...)` |
| The same, with data beside it that's only authenticated | `xchacha20poly1305_encrypt(message, nonce, key, additional)` and `..._decrypt` (recommended), or `chacha20poly1305_...` for RFC 8439 |
| Encrypt a file or stream | `open_secretstream_encryptor(key)`, `encrypt(*e, chunk, tag)`, `open_secretstream_decryptor(key, header)`, `decrypt(*d, chunk)`, `rekey`, `close` |
| Encrypt for somebody's public key | `box_encrypt(message, nonce, recipient_public, sender_secret)`, `box_decrypt(...)` |
| The same without saying who you are | `sealed_box_encrypt(message, recipient_public)`, `sealed_box_decrypt(sealed, recipient_pair)` |
| Sign | `sign(message, secret_key)`, `verify(signature, message, public_key)` |
| Agree on keys for a session | `kx_client_session_keys(client_pair, server_public)`, `kx_server_session_keys(server_pair, client_public)` |
| Make key pairs | `generate_key_pair(T)` with `Box_Key_Pair`, `Ed25519_Key_Pair` or `Kx_Key_Pair`, `key_pair_from_seed(T, seed)`, `box_public_key(secret)` |
| Hash, or authenticate with a key | `blake2b(data)`, `blake2b(data, key)`, `blake2b_into(out, data, key)`, and `Blake2b_Hasher` for pieces |
| **Store a password** | `hash_password(password, .INTERACTIVE)`, `verify_password(stored, password)`, `password_needs_rehash(stored, cost)` |
| Make a key from a password | `derive_key_from_password(password, salt, length, .MODERATE)` |
| Make keys from a master key | `derive_subkey(key, id, "8 chars!", length)` |
| Get random numbers | `random_bytes(Secretbox_Key)`, `random_bytes(count)`, `fill_random(buffer)`, `random_uniform(bound)` |
| Compare and wipe | `constant_time_equal(a, b)`, `is_all_zero(bytes)`, `secure_zero(buffer)` |
| Keep a secret in memory | `make_guarded_buffer(count)`, `protect(*buffer, .READ_ONLY)`, `close(*buffer)` |
| Turn bytes into text and back, in constant time, so it's safe for keys | `encode_hex`, `decode_hex`, `encode_base64`, `decode_base64` |
| Ask about the library | `sodium_version()`, `sodium_cpu_features()` |

| `Password_Cost` | Memory | Passes |
|---|---:|---:|
| `.INTERACTIVE` | 64 MiB | 2 |
| `.MODERATE` | 256 MiB | 3 |
| `.SENSITIVE` | 1 GiB | 4 |

`Password_Limits` takes others.

## Good to know

- **Never use a nonce twice with the same key.** Those with 24 bytes (secretbox, box and XChaCha20-Poly1305) can be random. ChaCha20-Poly1305's 12 bytes can't, for many messages with one key: count instead. Streams and sealed boxes have their own.
- **Streams that were cut short:** a decryptor refuses pieces that were changed, moved, repeated or left out. **Give the last piece the tag `.FINAL`, and check `decryptor.finished` at the end.** If it's false, something is missing.
- **Errors:** what can fail returns `ok` last, with an empty result. A decryption doesn't say why it failed, on purpose.
- **Keys and nonces** are arrays of a fixed size, so one of the wrong size doesn't compile. But kinds of the same size are interchangeable: a `Kx_Session_Key` passes as an `Aead_Key`.
- **Wiping:** key pairs and session keys are plain values. Call `secure_zero(*pair)` when you're done. For a secret that lives long, use a guarded buffer, which is kept out of swap where the system allows it.
- **`close`** wipes a stream's key, and a guarded buffer. It's safe twice. A stream that's zero or closed refuses to work.
- **Memory:** results come from `context.allocator`.
- **Password hashes** are the standard `$argon2id$v=19$...` text, so other programs with Argon2 can check them.
- **Threads:** every procedure can be called from any thread. Use a stream or a hasher from one at a time.

## Limits

| Only in the raw C API | Why |
|---|---|
| Ciphers without authentication, operations on curves, older NaCl forms, what's deprecated | They're easy to misuse |
| AES-256-GCM | It exists only on processors with AES instructions |
| AEGIS, SHA-2, HMAC, HKDF, SipHash, ML-KEM, X-Wing | Not wrapped |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Encrypting, a change that's noticed, signing and hashing |
| [encrypt_file](examples/encrypt_file.jai) | A file, encrypted in pieces with a password. It writes `notes.txt` and `notes.txt.enc` beside itself |
| [public_key](examples/public_key.jai) | Signing, boxes, and a key exchange |

## The raw C API

It's in `sodium/c`, with the names of libsodium's documentation:

```jai,ignore
C :: #import "sodium/c";
shared: [32] u8;
C.crypto_scalarmult(shared.data, my_secret.data, their_public.data);
```

## Using it at compile time

**Randomness is refused in `#run`,** on every platform: `random_bytes`, `fill_random`, `random_uniform`, `generate_key_pair`, `sealed_box_encrypt` and `hash_password` stop the compile with a message. A key or nonce made there would be the same in every copy of your program. What you calculate from a secret in your source runs, so don't put a real secret there.

Hashing works on Linux x64: `HASH :: #run blake2b("...")`. It needs `lib/linux-x64/libsodium.so`, which comes with the compiled library. Without it, such a call gives an error: a `libsodium` of the system's is never loaded instead.

## Testing

The tests compare with the values that the RFCs, NIST and libsodium publish. They change bits of ciphertexts, tags and signatures, and each change must be refused. They also check that the fast code for the processor is used. They and the examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with both files.

| Part | License | File |
|---|---|---|
| libsodium, (c) 2013-2026 Frank Denis | ISC | [libsodium-LICENSE](vendor/licenses/libsodium-LICENSE) |
| Parts of SHA-256, SHA-512 and scrypt, by Colin Percival and Alexander Peslyak | BSD-2-Clause | [libsodium-third-party.txt](vendor/licenses/libsodium-third-party.txt) |

**Packages up to 1.0.22-1 don't have** `libsodium-third-party.txt`.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
