// libsodium: modern, easy-to-use cryptography. Authenticated encryption with a shared key ([secretbox_encrypt], the
// AEADs [xchacha20poly1305_encrypt] and [chacha20poly1305_encrypt], and [Secretstream_Encryptor] for streams or
// files), public-key encryption ([box_encrypt], [sealed_box_encrypt]), Ed25519 signatures ([sign], [verify]), key
// exchange ([kx_client_session_keys]), BLAKE2b hashing ([blake2b]), Argon2id password hashing ([hash_password],
// [derive_key_from_password]), key derivation ([derive_subkey]), random bytes, constant-time comparison, wiping, and
// guarded memory for secrets ([make_guarded_buffer]).
//
// ```jai
// key := random_bytes(Secretbox_Key);
// nonce := random_bytes(Secretbox_Nonce); // never use a nonce twice with the same key
// sealed := secretbox_encrypt("attack at dawn", nonce, key);
// opened, ok := secretbox_decrypt(sealed, nonce, key);
// assert(ok && cast(string) opened == "attack at dawn");
//
// sealed[0] ^= 1; // any change is detected
// _, ok = secretbox_decrypt(sealed, nonce, key);
// assert(!ok);
// ```
//
// There is nothing to initialize: the first call runs `sodium_init` (once, safely from any thread), which picks the
// fastest code this CPU supports, such as AVX2 or AVX-512 for BLAKE2b, Argon2 and ChaCha20.
//
// Keys, nonces, tags and signatures are fixed-size arrays (`Secretbox_Key :: [32] u8`), so one of the wrong size
// doesn't compile. Messages and other data may be a `string`, a `[] u8` or an array of `u8`. Randomness refuses to run
// at compile time, where it would bake a key or nonce into the executable.
//
// Memory: libsodium allocates only for Argon2's working memory (`malloc`) and [make_guarded_buffer]'s pages (`mmap`),
// never from `context.allocator`; everything this module returns, such as ciphertexts, plaintexts and digests of
// chosen length, is allocated from `context.allocator` and the caller frees it, so `,, temp` works on any call.
//
// The raw C API, with every primitive libsodium has under its C names (`crypto_box_easy`), stays out of plain imports.
// To reach it, write `C :: #import "sodium/c";`, which is the module this one uses.

#import "Basic";
#import "Atomics";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// ---- Library ---------------------------------------------------------------------------------------------------

// The libsodium version linked, such as "1.0.22". Static: don't free it.
sodium_version :: () -> string {
    return to_string(C.sodium_version_string());
} @UseResult

// What the CPU offers, as libsodium detected it. libsodium uses these to pick its implementations: on x64, AVX2 or
// AVX-512F for BLAKE2b and Argon2, AVX2 or SSSE3 for ChaCha20, AES-NI with PCLMUL for AES-GCM and AEGIS; on arm64, the
// ARM Crypto extensions for AES-GCM and AEGIS.
Sodium_Cpu_Features :: struct {
    neon: bool;
    armcrypto: bool;
    sse2: bool;
    sse3: bool;
    ssse3: bool;
    sse41: bool;
    avx: bool;
    avx2: bool;
    avx512f: bool;
    pclmul: bool;
    aesni: bool;
    rdrand: bool;
}

// What this CPU offers to libsodium. See [Sodium_Cpu_Features].
sodium_cpu_features :: () -> Sodium_Cpu_Features {
    ensure_initialized();
    f: Sodium_Cpu_Features;
    f.neon = C.sodium_runtime_has_neon() == 1;
    f.armcrypto = C.sodium_runtime_has_armcrypto() == 1;
    f.sse2 = C.sodium_runtime_has_sse2() == 1;
    f.sse3 = C.sodium_runtime_has_sse3() == 1;
    f.ssse3 = C.sodium_runtime_has_ssse3() == 1;
    f.sse41 = C.sodium_runtime_has_sse41() == 1;
    f.avx = C.sodium_runtime_has_avx() == 1;
    f.avx2 = C.sodium_runtime_has_avx2() == 1;
    f.avx512f = C.sodium_runtime_has_avx512f() == 1;
    f.pclmul = C.sodium_runtime_has_pclmul() == 1;
    f.aesni = C.sodium_runtime_has_aesni() == 1;
    f.rdrand = C.sodium_runtime_has_rdrand() == 1;
    return f;
} @UseResult

// ---- Random bytes ------------------------------------------------------------------------------------------------

// A fixed-size array of random bytes, such as a key or a nonce, from the operating system's secure generator.
// Refuses to run at compile time.
//
// ```jai
// key := random_bytes(Aead_Key);
// nonce := random_bytes(Xchacha20poly1305_Nonce);
// assert(!is_all_zero(key) && nonce.count == 24);
// ```
random_bytes :: ($T: Type) -> T #modify {
    info := cast(*Type_Info) T;
    if info.type == .ARRAY {
        array := cast(*Type_Info_Array) info;
        if array.array_type == .FIXED && array.element_type == type_info(u8) return true;
    }
    return false, tprint("sodium.random_bytes: % isn't a fixed-size array of u8, such as Secretbox_Key; for a slice, pass a count", T);
} {
    result: T;
    fill_random(result);
    return result;
} @UseResult

// `count` random bytes, from `context.allocator`. Refuses to run at compile time.
random_bytes :: (count: int) -> [] u8 {
    assert(count >= 0, "sodium.random_bytes: negative count %", count);
    result := NewArray(count, u8, false);
    fill_random(result);
    return result;
} @UseResult

// Fills `buffer` with random bytes from the operating system's secure generator. Refuses to run at compile time.
fill_random :: (buffer: [] u8) {
    refuse_at_compile_time("fill_random");
    ensure_initialized();
    if buffer.count C.randombytes_buf(buffer.data, cast(u64) buffer.count);
}

// A random number from 0 up to, but not including, `upper_bound`, with every value equally likely. 0 for a bound of 0
// or 1. Refuses to run at compile time.
//
// ```jai
// die := random_uniform(6) + 1;
// assert(die >= 1 && die <= 6);
// ```
random_uniform :: (upper_bound: u32) -> u32 {
    refuse_at_compile_time("random_uniform");
    ensure_initialized();
    return C.randombytes_uniform(upper_bound);
} @UseResult

// ---- Comparing and wiping ----------------------------------------------------------------------------------------

// True if `a` and `b` hold the same bytes. Its time depends only on the length, never on where they differ, so use it
// to compare secrets, such as tags and tokens. Inputs of different lengths are unequal, and lengths aren't secret.
//
// ```jai
// assert(constant_time_equal("token", "token"));
// assert(!constant_time_equal("token", "tokem"));
// assert(!constant_time_equal("token", "tokens"));
// ```
constant_time_equal :: (a: $A, b: $B) -> bool #modify {
    return bytes_only("constant_time_equal", A, B);
} {
    x, y := as_bytes(a), as_bytes(b);
    if x.count != y.count return false;
    if x.count == 0 return true;
    ensure_initialized();
    return C.sodium_memcmp(x.data, y.data, cast(u64) x.count) == 0;
} @UseResult

// True if every byte of `bytes` is zero, in time that depends only on the length.
is_all_zero :: (bytes: $T) -> bool #modify {
    return bytes_only("is_all_zero", T);
} {
    b := as_bytes(bytes);
    if b.count == 0 return true;
    ensure_initialized();
    return C.sodium_is_zero(b.data, cast(u64) b.count) == 1;
} @UseResult

// Overwrites `buffer` with zeros in a way the compiler can't optimize away, as a plain loop over a buffer that's about
// to be freed might be. Use it on keys and plaintexts once you're done with them.
//
// ```jai
// key := random_bytes(Secretbox_Key);
// secure_zero(key);
// assert(is_all_zero(key));
// ```
secure_zero :: (buffer: [] u8) {
    if buffer.count C.sodium_memzero(buffer.data, cast(u64) buffer.count);
}

// Overwrites the value `pointer` points to with zeros, such as a key pair: `secure_zero(*pair)`.
secure_zero :: (pointer: *$T) {
    C.sodium_memzero(pointer, size_of(T));
}

// ---- Guarded memory ---------------------------------------------------------------------------------------------

// Memory for secrets, from libsodium's `sodium_malloc`: whole pages of its own, with an inaccessible page on each
// side, so overrunning it crashes rather than leaking; kept out of swap where the system allows; and wiped when
// closed. `bytes` is where to write. Make one with [make_guarded_buffer], change its protection with [protect], and
// release it with [close].
//
// Each costs at least three pages of address space, so keep one for a key, not one for every message.
Guarded_Buffer :: struct {
    bytes: [] u8;
}

// What a [Guarded_Buffer] allows, set with [protect]. Reading or writing what isn't allowed crashes the program.
Guarded_Access :: enum u8 {
    READ_WRITE;
    READ_ONLY;
    NO_ACCESS;
}

// A guarded buffer of `count` bytes, readable and writable. Its contents start out as filler, not zeros. Fails if the
// system has no memory to give, or for a negative count. Release it with [close].
//
// ```jai
// buffer, ok := make_guarded_buffer(32);
// defer close(*buffer);
// assert(ok && buffer.bytes.count == 32);
// fill_random(buffer.bytes);
// assert(protect(*buffer, .READ_ONLY));
// ```
make_guarded_buffer :: (count: int) -> Guarded_Buffer, ok: bool {
    if count < 0 return .{}, false;
    ensure_initialized();
    memory := C.sodium_malloc(cast(u64) count);
    if !memory return .{}, false;
    result: Guarded_Buffer;
    result.bytes.data = memory;
    result.bytes.count = count;
    return result, true;
} @Opens

// Sets what a [Guarded_Buffer] allows. False for a zero or closed buffer, or if the system refuses.
protect :: (buffer: *Guarded_Buffer, access: Guarded_Access) -> ok: bool {
    if !buffer.bytes.data return false;
    if access == {
        case .READ_WRITE; return C.sodium_mprotect_readwrite(buffer.bytes.data) == 0;
        case .READ_ONLY; return C.sodium_mprotect_readonly(buffer.bytes.data) == 0;
        case .NO_ACCESS; return C.sodium_mprotect_noaccess(buffer.bytes.data) == 0;
    }
    return false;
}

// Wipes and releases a [Guarded_Buffer], whatever its protection, and zeroes the struct. Safe twice, and on a zero
// value.
close :: (buffer: *Guarded_Buffer) {
    if buffer.bytes.data C.sodium_free(buffer.bytes.data);
    buffer.* = .{};
}

// ---- Hex and Base64 ---------------------------------------------------------------------------------------------

// Lower-case hex for `bytes`, from `context.allocator`. Its time doesn't depend on the bytes, so it's safe for keys.
//
// ```jai
// assert(encode_hex(u8.[0xde, 0xad, 0xbe, 0xef]) == "deadbeef");
// ```
encode_hex :: (bytes: $T) -> string #modify {
    return bytes_only("encode_hex", T);
} {
    b := as_bytes(bytes);
    if b.count == 0 return "";
    ensure_initialized();
    text := alloc_string(b.count * 2 + 1);
    C.sodium_bin2hex(text.data, cast(u64) text.count, b.data, cast(u64) b.count);
    text.count -= 1; // the terminating zero
    return text;
} @UseResult

// The bytes `text` spells in hex, either case, from `context.allocator`. Characters in `ignore`, such as ": ", may
// appear between pairs of digits. Fails on anything else, or an odd number of digits.
//
// ```jai
// bytes, ok := decode_hex("DE:AD:be:ef", ignore = ":");
// assert(ok && bytes.count == 4 && bytes[0] == 0xde && bytes[3] == 0xef);
// _, ok = decode_hex("abc");
// assert(!ok);
// ```
decode_hex :: (text: string, ignore := "") -> [] u8, ok: bool {
    if text.count == 0 return .[], true;
    ensure_initialized();
    result := NewArray(text.count / 2, u8, false);
    written: u64;
    end: *u8;
    status := C.sodium_hex2bin(result.data, cast(u64) result.count, text.data, cast(u64) text.count,
        ifx ignore then temp_c_string(ignore) else null, *written, *end);
    if status != 0 || end != text.data + text.count {
        array_free(result);
        return .[], false;
    }
    result.count = cast(int) written;
    return result, true;
} @UseResult

// The alphabets and padding [encode_base64] and [decode_base64] can use.
Sodium_Base64_Variant :: enum s32 {
    ORIGINAL :: 1; // `+` and `/`, padded with `=`
    ORIGINAL_NO_PADDING :: 3;
    URLSAFE :: 5; // `-` and `_`, padded with `=`
    URLSAFE_NO_PADDING :: 7;
}

// Base64 for `bytes`, from `context.allocator`. Its time doesn't depend on the bytes.
//
// ```jai
// assert(encode_base64("hello") == "aGVsbG8=");
// assert(encode_base64("hello", .URLSAFE_NO_PADDING) == "aGVsbG8");
// ```
encode_base64 :: (bytes: $T, variant := Sodium_Base64_Variant.ORIGINAL) -> string #modify {
    return bytes_only("encode_base64", T);
} {
    b := as_bytes(bytes);
    if b.count == 0 return "";
    ensure_initialized();
    text := alloc_string((b.count + 2) / 3 * 4 + 1);
    C.sodium_bin2base64(text.data, cast(u64) text.count, b.data, cast(u64) b.count, cast(s32) variant);
    text.count = c_style_strlen(text.data);
    return text;
} @UseResult

// The bytes `text` holds in Base64 of the given variant, from `context.allocator`. Characters in `ignore`, such as
// "\r\n", may appear anywhere. Fails on anything else.
//
// ```jai
// bytes, ok := decode_base64("aGVsbG8=");
// assert(ok && cast(string) bytes == "hello");
// _, ok = decode_base64("aGVsbG8"); // the padding is missing
// assert(!ok);
// ```
decode_base64 :: (text: string, variant := Sodium_Base64_Variant.ORIGINAL, ignore := "") -> [] u8, ok: bool {
    if text.count == 0 return .[], true;
    ensure_initialized();
    result := NewArray(text.count / 4 * 3 + 3, u8, false);
    written: u64;
    end: *u8;
    status := C.sodium_base642bin(result.data, cast(u64) result.count, text.data, cast(u64) text.count,
        ifx ignore then temp_c_string(ignore) else null, *written, *end, cast(s32) variant);
    if status != 0 || end != text.data + text.count {
        array_free(result);
        return .[], false;
    }
    result.count = cast(int) written;
    return result, true;
} @UseResult

// ---- Secret-key encryption: secretbox ----------------------------------------------------------------------------

// A key for [secretbox_encrypt]. Make one with `random_bytes(Secretbox_Key)`.
Secretbox_Key :: [32] u8;

// A nonce for [secretbox_encrypt]: never use one twice with the same key. 24 bytes is enough to choose them at
// random, with `random_bytes(Secretbox_Nonce)`.
Secretbox_Nonce :: [24] u8;
// How many bytes [secretbox_encrypt] adds to a message: the authentication tag.
SECRETBOX_MAC_BYTES :: 16;

// Encrypts and authenticates `message` with XSalsa20-Poly1305, libsodium's `crypto_secretbox_easy`. The result, from
// `context.allocator`, is [SECRETBOX_MAC_BYTES] longer than the message. Send the nonce along with it: it isn't
// secret, but [secretbox_decrypt] needs it.
secretbox_encrypt :: (message: $T, nonce: Secretbox_Nonce, key: Secretbox_Key) -> [] u8 #modify {
    return bytes_only("secretbox_encrypt", T);
} {
    m := as_bytes(message);
    ensure_initialized();
    result := NewArray(m.count + SECRETBOX_MAC_BYTES, u8, false);
    C.crypto_secretbox_easy(result.data, m.data, cast(u64) m.count, nonce.data, key.data);
    return result;
} @UseResult

// Checks and decrypts what [secretbox_encrypt] made. Fails, returning nothing, if a single bit of the ciphertext, the
// nonce or the key differs from what was used. The message comes from `context.allocator`.
secretbox_decrypt :: (ciphertext: $T, nonce: Secretbox_Nonce, key: Secretbox_Key) -> [] u8, ok: bool #modify {
    return bytes_only("secretbox_decrypt", T);
} {
    c := as_bytes(ciphertext);
    if c.count < SECRETBOX_MAC_BYTES return .[], false;
    ensure_initialized();
    result := NewArray(c.count - SECRETBOX_MAC_BYTES, u8, false);
    if C.crypto_secretbox_open_easy(result.data, c.data, cast(u64) c.count, nonce.data, key.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// ---- Secret-key encryption: AEAD ---------------------------------------------------------------------------------

// A key for [xchacha20poly1305_encrypt] and [chacha20poly1305_encrypt]. Make one with `random_bytes(Aead_Key)`.
Aead_Key :: [32] u8;

// A nonce for [xchacha20poly1305_encrypt]: never use one twice with the same key. 24 bytes is enough to choose them
// at random, with `random_bytes(Xchacha20poly1305_Nonce)`.
Xchacha20poly1305_Nonce :: [24] u8;
// A nonce for [chacha20poly1305_encrypt]: never use one twice with the same key. 12 bytes is too few to choose at
// random for many messages: count them instead, or use XChaCha20-Poly1305.
Chacha20poly1305_Nonce :: [12] u8;
// How many bytes the AEADs add to a message: the authentication tag.
AEAD_TAG_BYTES :: 16;

// Encrypts and authenticates `message` with XChaCha20-Poly1305, also authenticating `additional`, data that travels
// in the clear, such as a header. This is the AEAD to choose. The result, from `context.allocator`, is
// [AEAD_TAG_BYTES] longer than the message.
//
// ```jai
// key := random_bytes(Aead_Key);
// nonce := random_bytes(Xchacha20poly1305_Nonce);
// sealed := xchacha20poly1305_encrypt("payload", nonce, key, additional = "header v1");
// opened, ok := xchacha20poly1305_decrypt(sealed, nonce, key, additional = "header v1");
// assert(ok && cast(string) opened == "payload");
// _, ok = xchacha20poly1305_decrypt(sealed, nonce, key, additional = "header v2");
// assert(!ok);
// ```
xchacha20poly1305_encrypt :: (message: $T, nonce: Xchacha20poly1305_Nonce, key: Aead_Key, additional: $A) -> [] u8 #modify {
    return bytes_only("xchacha20poly1305_encrypt", T, A);
} {
    return aead_encrypt(C.crypto_aead_xchacha20poly1305_ietf_encrypt, as_bytes(message), as_bytes(additional), nonce.data, key.data);
} @UseResult

// Encrypts and authenticates `message` with XChaCha20-Poly1305, with no additional data.
xchacha20poly1305_encrypt :: (message: $T, nonce: Xchacha20poly1305_Nonce, key: Aead_Key) -> [] u8 #modify {
    return bytes_only("xchacha20poly1305_encrypt", T);
} {
    return aead_encrypt(C.crypto_aead_xchacha20poly1305_ietf_encrypt, as_bytes(message), .[], nonce.data, key.data);
} @UseResult

// Checks and decrypts what [xchacha20poly1305_encrypt] made, with the same additional data. Fails, returning nothing,
// if a single bit of the ciphertext, the additional data, the nonce or the key differs. From `context.allocator`.
xchacha20poly1305_decrypt :: (ciphertext: $T, nonce: Xchacha20poly1305_Nonce, key: Aead_Key, additional: $A) -> [] u8, ok: bool #modify {
    return bytes_only("xchacha20poly1305_decrypt", T, A);
} {
    result, ok := aead_decrypt(C.crypto_aead_xchacha20poly1305_ietf_decrypt, as_bytes(ciphertext), as_bytes(additional), nonce.data, key.data);
    return result, ok;
} @UseResult

// Checks and decrypts what [xchacha20poly1305_encrypt] made with no additional data.
xchacha20poly1305_decrypt :: (ciphertext: $T, nonce: Xchacha20poly1305_Nonce, key: Aead_Key) -> [] u8, ok: bool #modify {
    return bytes_only("xchacha20poly1305_decrypt", T);
} {
    result, ok := aead_decrypt(C.crypto_aead_xchacha20poly1305_ietf_decrypt, as_bytes(ciphertext), .[], nonce.data, key.data);
    return result, ok;
} @UseResult

// Encrypts and authenticates `message` with ChaCha20-Poly1305 as in RFC 8439 (the IETF construction), also
// authenticating `additional`. Its 12-byte nonce makes it the one to use where a protocol requires it; otherwise
// prefer [xchacha20poly1305_encrypt]. The result, from `context.allocator`, is [AEAD_TAG_BYTES] longer.
chacha20poly1305_encrypt :: (message: $T, nonce: Chacha20poly1305_Nonce, key: Aead_Key, additional: $A) -> [] u8 #modify {
    return bytes_only("chacha20poly1305_encrypt", T, A);
} {
    return aead_encrypt(C.crypto_aead_chacha20poly1305_ietf_encrypt, as_bytes(message), as_bytes(additional), nonce.data, key.data);
} @UseResult

// Encrypts and authenticates `message` with ChaCha20-Poly1305 (RFC 8439), with no additional data.
chacha20poly1305_encrypt :: (message: $T, nonce: Chacha20poly1305_Nonce, key: Aead_Key) -> [] u8 #modify {
    return bytes_only("chacha20poly1305_encrypt", T);
} {
    return aead_encrypt(C.crypto_aead_chacha20poly1305_ietf_encrypt, as_bytes(message), .[], nonce.data, key.data);
} @UseResult

// Checks and decrypts what [chacha20poly1305_encrypt] made, with the same additional data. Fails, returning nothing,
// if anything differs. From `context.allocator`.
chacha20poly1305_decrypt :: (ciphertext: $T, nonce: Chacha20poly1305_Nonce, key: Aead_Key, additional: $A) -> [] u8, ok: bool #modify {
    return bytes_only("chacha20poly1305_decrypt", T, A);
} {
    result, ok := aead_decrypt(C.crypto_aead_chacha20poly1305_ietf_decrypt, as_bytes(ciphertext), as_bytes(additional), nonce.data, key.data);
    return result, ok;
} @UseResult

// Checks and decrypts what [chacha20poly1305_encrypt] made with no additional data.
chacha20poly1305_decrypt :: (ciphertext: $T, nonce: Chacha20poly1305_Nonce, key: Aead_Key) -> [] u8, ok: bool #modify {
    return bytes_only("chacha20poly1305_decrypt", T);
} {
    result, ok := aead_decrypt(C.crypto_aead_chacha20poly1305_ietf_decrypt, as_bytes(ciphertext), .[], nonce.data, key.data);
    return result, ok;
} @UseResult

// ---- Streams: secretstream ---------------------------------------------------------------------------------------

// A key for [open_secretstream_encryptor]. Make one with `random_bytes(Secretstream_Key)`.
Secretstream_Key :: [32] u8;

// What [open_secretstream_encryptor] gives and [open_secretstream_decryptor] needs: send it first. It isn't secret.
Secretstream_Header :: [24] u8;
// How many bytes [encrypt] adds to each message of a stream.
SECRETSTREAM_OVERHEAD_BYTES :: 17;

// What a message of a secretstream marks, authenticated along with it.
Secretstream_Tag :: enum u8 {
    MESSAGE :: 0; // An ordinary message
    PUSH :: 1; // The end of a set of messages, such as a line or a record
    REKEY :: 2; // Both sides change key after this message, forgetting the old one
    FINAL :: 3; // The last message. [decrypt] accepts nothing after it
}

// Encrypts a sequence of messages, such as the chunks of a file, with XChaCha20-Poly1305 under one key and no
// nonces to manage: the receiver detects any message changed, dropped, repeated or reordered, and with `.FINAL` on
// the last, a stream cut short. Make one with [open_secretstream_encryptor], and [close] it to wipe its state.
//
// ```jai
// key := random_bytes(Secretstream_Key);
// encryptor, header := open_secretstream_encryptor(key);
// defer close(*encryptor);
// first := encrypt(*encryptor, "chunk one");
// last := encrypt(*encryptor, "chunk two", .FINAL);
//
// decryptor, opened := open_secretstream_decryptor(key, header);
// defer close(*decryptor);
// text, tag, ok := decrypt(*decryptor, first);
// assert(opened && ok && cast(string) text == "chunk one" && tag == .MESSAGE);
// text, tag, ok = decrypt(*decryptor, last);
// assert(ok && cast(string) text == "chunk two" && tag == .FINAL && decryptor.finished);
// ```
Secretstream_Encryptor :: struct {
    state: C.crypto_secretstream_xchacha20poly1305_state;
    open: bool;
    finished: bool; // A `.FINAL` message has been encrypted, so [encrypt] accepts nothing more.
}

// Receives what a [Secretstream_Encryptor] made. Make one with [open_secretstream_decryptor], and [close] it.
Secretstream_Decryptor :: struct {
    state: C.crypto_secretstream_xchacha20poly1305_state;
    open: bool;
    // A `.FINAL` message has arrived. If the input ends without it, the stream was cut short: treat it as an error.
    finished: bool;
}

// Starts encrypting a stream under `key`. Send the header to the receiver first. [close] the result.
open_secretstream_encryptor :: (key: Secretstream_Key) -> Secretstream_Encryptor, Secretstream_Header {
    ensure_initialized();
    result: Secretstream_Encryptor;
    header: Secretstream_Header;
    C.crypto_secretstream_xchacha20poly1305_init_push(*result.state, header.data, key.data);
    result.open = true;
    return result, header;
} @Opens

// Starts decrypting a stream from its header. Fails for a header that can't be one. [close] the result either way.
open_secretstream_decryptor :: (key: Secretstream_Key, header: Secretstream_Header) -> Secretstream_Decryptor, ok: bool {
    ensure_initialized();
    result: Secretstream_Decryptor;
    if C.crypto_secretstream_xchacha20poly1305_init_pull(*result.state, header.data, key.data) != 0 return .{}, false;
    result.open = true;
    return result, true;
} @Opens

// Encrypts the next message of a stream, marked with `tag`, also authenticating `additional`. The result, from
// `context.allocator`, is [SECRETSTREAM_OVERHEAD_BYTES] longer than the message. Fails, returning nothing, on a zero or
// closed encryptor, or after a `.FINAL` message.
encrypt :: (encryptor: *Secretstream_Encryptor, message: $T, tag := Secretstream_Tag.MESSAGE, additional: $A) -> [] u8, ok: bool #modify {
    return bytes_only("encrypt", T, A);
} {
    result, ok := secretstream_push(encryptor, as_bytes(message), tag, as_bytes(additional));
    return result, ok;
}

// Encrypts the next message of a stream, marked with `tag`, with no additional data.
encrypt :: (encryptor: *Secretstream_Encryptor, message: $T, tag := Secretstream_Tag.MESSAGE) -> [] u8, ok: bool #modify {
    return bytes_only("encrypt", T);
} {
    result, ok := secretstream_push(encryptor, as_bytes(message), tag, .[]);
    return result, ok;
}

// Checks and decrypts the next message of a stream, with the additional data it was encrypted with, and returns it
// from `context.allocator` with its tag. Fails, returning nothing, if the message was changed or is out of order, on
// a zero or closed decryptor, or after a `.FINAL` message. A failed message leaves the decryptor as it was.
decrypt :: (decryptor: *Secretstream_Decryptor, ciphertext: $T, additional: $A) -> [] u8, Secretstream_Tag, ok: bool #modify {
    return bytes_only("decrypt", T, A);
} {
    result, tag, ok := secretstream_pull(decryptor, as_bytes(ciphertext), as_bytes(additional));
    return result, tag, ok;
}

// Checks and decrypts the next message of a stream that has no additional data.
decrypt :: (decryptor: *Secretstream_Decryptor, ciphertext: $T) -> [] u8, Secretstream_Tag, ok: bool #modify {
    return bytes_only("decrypt", T);
} {
    result, tag, ok := secretstream_pull(decryptor, as_bytes(ciphertext), .[]);
    return result, tag, ok;
}

// Changes key at this point of the stream, forgetting the old one, without sending anything. The other side must call
// it at the same point. False on a zero or closed encryptor.
rekey :: (encryptor: *Secretstream_Encryptor) -> ok: bool {
    if !encryptor.open return false;
    C.crypto_secretstream_xchacha20poly1305_rekey(*encryptor.state);
    return true;
}

// The receiving side of [rekey]: call it at the same point of the stream.
rekey :: (decryptor: *Secretstream_Decryptor) -> ok: bool {
    if !decryptor.open return false;
    C.crypto_secretstream_xchacha20poly1305_rekey(*decryptor.state);
    return true;
}

// Wipes an encryptor's key. Safe twice, and on a zero value.
close :: (encryptor: *Secretstream_Encryptor) {
    C.sodium_memzero(encryptor, size_of(Secretstream_Encryptor));
}

// Wipes a decryptor's key. Safe twice, and on a zero value.
close :: (decryptor: *Secretstream_Decryptor) {
    C.sodium_memzero(decryptor, size_of(Secretstream_Decryptor));
}

// ---- Public-key encryption: box and sealed boxes -----------------------------------------------------------------

// A public key for [box_encrypt] and [sealed_box_encrypt]: an X25519 point. Share it freely.
Box_Public_Key :: [32] u8;
// A secret key for [box_encrypt] and [box_decrypt]: an X25519 scalar. Keep it secret.
Box_Secret_Key :: [32] u8;
// A nonce for [box_encrypt]: never use one twice with the same pair of keys. 24 bytes is enough to choose them at
// random, with `random_bytes(Box_Nonce)`.
Box_Nonce :: [24] u8;
// How many bytes [box_encrypt] adds to a message.
BOX_MAC_BYTES :: 16;
// How many bytes [sealed_box_encrypt] adds to a message: an ephemeral public key and a tag.
SEALED_BOX_OVERHEAD_BYTES :: 48;

// A key pair for public-key encryption. Make one with `generate_key_pair(Box_Key_Pair)`, or from a seed with
// [key_pair_from_seed]. When done with it, `secure_zero(*pair)`.
Box_Key_Pair :: struct {
    public_key: Box_Public_Key;
    secret_key: Box_Secret_Key;
}

// A key pair for signatures. Make one with `generate_key_pair(Ed25519_Key_Pair)`, or from a seed with
// [key_pair_from_seed]. When done with it, `secure_zero(*pair)`.
Ed25519_Key_Pair :: struct {
    public_key: Ed25519_Public_Key;
    secret_key: Ed25519_Secret_Key;
}

// A key pair for [kx_client_session_keys] and [kx_server_session_keys]. Make one with
// `generate_key_pair(Kx_Key_Pair)`, or from a seed with [key_pair_from_seed]. When done with it, `secure_zero(*pair)`.
Kx_Key_Pair :: struct {
    public_key: Kx_Public_Key;
    secret_key: Kx_Secret_Key;
}

// A new random key pair of type `T`: [Box_Key_Pair], [Ed25519_Key_Pair] or [Kx_Key_Pair]. Refuses to run at
// compile time.
//
// ```jai
// alice := generate_key_pair(Box_Key_Pair);
// bob := generate_key_pair(Box_Key_Pair);
// nonce := random_bytes(Box_Nonce);
// sealed, ok := box_encrypt("hi Bob", nonce, bob.public_key, alice.secret_key);
// opened:, ok = box_decrypt(sealed, nonce, alice.public_key, bob.secret_key);
// assert(ok && cast(string) opened == "hi Bob");
// ```
generate_key_pair :: ($T: Type) -> T #modify {
    return is_key_pair(T, "generate_key_pair");
} {
    refuse_at_compile_time("generate_key_pair");
    ensure_initialized();
    pair: T;
    #if T == Box_Key_Pair C.crypto_box_keypair(pair.public_key.data, pair.secret_key.data);
    else #if T == Ed25519_Key_Pair C.crypto_sign_keypair(pair.public_key.data, pair.secret_key.data);
    else C.crypto_kx_keypair(pair.public_key.data, pair.secret_key.data);
    return pair;
} @UseResult

// The key pair of type `T` that a 32-byte secret `seed` always gives: [Box_Key_Pair], [Ed25519_Key_Pair] or
// [Kx_Key_Pair]. For Ed25519, the seed is RFC 8032's private key. The seed is as secret as the key pair.
//
// ```jai
// seed: [32] u8;
// pair := key_pair_from_seed(Ed25519_Key_Pair, seed);
// assert(constant_time_equal(pair.public_key, key_pair_from_seed(Ed25519_Key_Pair, seed).public_key));
// ```
key_pair_from_seed :: ($T: Type, seed: [32] u8) -> T #modify {
    return is_key_pair(T, "key_pair_from_seed");
} {
    ensure_initialized();
    pair: T;
    #if T == Box_Key_Pair C.crypto_box_seed_keypair(pair.public_key.data, pair.secret_key.data, seed.data);
    else #if T == Ed25519_Key_Pair C.crypto_sign_seed_keypair(pair.public_key.data, pair.secret_key.data, seed.data);
    else C.crypto_kx_seed_keypair(pair.public_key.data, pair.secret_key.data, seed.data);
    return pair;
} @UseResult

// The public key belonging to a box secret key: X25519 of the secret key and the base point, as in RFC 7748.
box_public_key :: (secret_key: Box_Secret_Key) -> Box_Public_Key {
    ensure_initialized();
    result: Box_Public_Key;
    C.crypto_scalarmult_base(result.data, secret_key.data);
    return result;
} @UseResult

// Encrypts and authenticates `message` from the owner of `sender` to the owner of `recipient`, with
// X25519-XSalsa20-Poly1305 (`crypto_box_easy`). The recipient also learns it came from the sender. The result, from
// `context.allocator`, is [BOX_MAC_BYTES] longer than the message. Fails for a public key that would make the shared
// secret zero.
box_encrypt :: (message: $T, nonce: Box_Nonce, recipient: Box_Public_Key, sender: Box_Secret_Key) -> [] u8, ok: bool #modify {
    return bytes_only("box_encrypt", T);
} {
    m := as_bytes(message);
    ensure_initialized();
    result := NewArray(m.count + BOX_MAC_BYTES, u8, false);
    if C.crypto_box_easy(result.data, m.data, cast(u64) m.count, nonce.data, recipient.data, sender.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// Checks and decrypts what [box_encrypt] made, as its recipient. Fails, returning nothing, if the ciphertext was
// changed, or it wasn't made by `sender` for `recipient` with this nonce. From `context.allocator`.
box_decrypt :: (ciphertext: $T, nonce: Box_Nonce, sender: Box_Public_Key, recipient: Box_Secret_Key) -> [] u8, ok: bool #modify {
    return bytes_only("box_decrypt", T);
} {
    c := as_bytes(ciphertext);
    if c.count < BOX_MAC_BYTES return .[], false;
    ensure_initialized();
    result := NewArray(c.count - BOX_MAC_BYTES, u8, false);
    if C.crypto_box_open_easy(result.data, c.data, cast(u64) c.count, nonce.data, sender.data, recipient.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// Encrypts `message` for the owner of `recipient` anonymously (`crypto_box_seal`): only they can read it, and nobody,
// not even they, can tell who sent it. No nonce is needed. The result, from `context.allocator`, is
// [SEALED_BOX_OVERHEAD_BYTES] longer than the message. Refuses to run at compile time.
//
// ```jai
// server := generate_key_pair(Box_Key_Pair);
// sealed, ok := sealed_box_encrypt("anonymous tip", server.public_key);
// opened:, ok = sealed_box_decrypt(sealed, server);
// assert(ok && cast(string) opened == "anonymous tip");
// ```
sealed_box_encrypt :: (message: $T, recipient: Box_Public_Key) -> [] u8, ok: bool #modify {
    return bytes_only("sealed_box_encrypt", T);
} {
    refuse_at_compile_time("sealed_box_encrypt");
    m := as_bytes(message);
    ensure_initialized();
    result := NewArray(m.count + SEALED_BOX_OVERHEAD_BYTES, u8, false);
    if C.crypto_box_seal(result.data, m.data, cast(u64) m.count, recipient.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// Checks and decrypts what [sealed_box_encrypt] made for `recipient`. Fails, returning nothing, if it was changed or
// was for someone else. From `context.allocator`.
sealed_box_decrypt :: (ciphertext: $T, recipient: Box_Key_Pair) -> [] u8, ok: bool #modify {
    return bytes_only("sealed_box_decrypt", T);
} {
    c := as_bytes(ciphertext);
    if c.count < SEALED_BOX_OVERHEAD_BYTES return .[], false;
    ensure_initialized();
    result := NewArray(c.count - SEALED_BOX_OVERHEAD_BYTES, u8, false);
    if C.crypto_box_seal_open(result.data, c.data, cast(u64) c.count, recipient.public_key.data, recipient.secret_key.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// ---- Signatures: Ed25519 ---------------------------------------------------------------------------------------

// An Ed25519 public key, for [verify]. Share it freely.
Ed25519_Public_Key :: [32] u8;

// An Ed25519 secret key, for [sign]: libsodium's 64-byte form, the RFC 8032 private key (the seed) followed by the
// public key. Keep it secret.
Ed25519_Secret_Key :: [64] u8;
// An Ed25519 signature.
Ed25519_Signature :: [64] u8;

// Signs `message` with Ed25519 (RFC 8032). Anyone with the public key can check it with [verify]. Signing the same
// message with the same key always gives the same signature.
//
// ```jai
// pair := generate_key_pair(Ed25519_Key_Pair);
// signature := sign("release 1.0", pair.secret_key);
// assert(verify(signature, "release 1.0", pair.public_key));
// assert(!verify(signature, "release 1.1", pair.public_key));
// ```
sign :: (message: $T, secret_key: Ed25519_Secret_Key) -> Ed25519_Signature #modify {
    return bytes_only("sign", T);
} {
    m := as_bytes(message);
    ensure_initialized();
    signature: Ed25519_Signature;
    C.crypto_sign_detached(signature.data, null, m.data, cast(u64) m.count, secret_key.data);
    return signature;
} @UseResult

// True if `signature` is a valid Ed25519 signature of exactly `message` by the owner of `public_key`.
verify :: (signature: Ed25519_Signature, message: $T, public_key: Ed25519_Public_Key) -> bool #modify {
    return bytes_only("verify", T);
} {
    m := as_bytes(message);
    ensure_initialized();
    return C.crypto_sign_verify_detached(signature.data, m.data, cast(u64) m.count, public_key.data) == 0;
} @UseResult

// ---- Key exchange --------------------------------------------------------------------------------------------------

// A public key for key exchange. Share it freely.
Kx_Public_Key :: [32] u8;

// A secret key for key exchange. Keep it secret.
Kx_Secret_Key :: [32] u8;
// One of the two keys [kx_client_session_keys] and [kx_server_session_keys] give, 32 bytes, such as an [Aead_Key].
Kx_Session_Key :: [32] u8;

// The two keys of a session: one for each direction. The client's `transmit` is the server's `receive`, and the other
// way round. When done with them, `secure_zero(*keys)`.
Kx_Session_Keys :: struct {
    receive: Kx_Session_Key;
    transmit: Kx_Session_Key;
}

// The client's session keys, from its key pair and the server's public key (`crypto_kx_client_session_keys`). Fails
// for a server key that isn't acceptable.
//
// ```jai
// client := generate_key_pair(Kx_Key_Pair);
// server := generate_key_pair(Kx_Key_Pair);
// c, ok := kx_client_session_keys(client, server.public_key);
// s, ok2 := kx_server_session_keys(server, client.public_key);
// assert(ok && ok2);
// assert(constant_time_equal(c.transmit, s.receive) && constant_time_equal(c.receive, s.transmit));
// ```
kx_client_session_keys :: (client: Kx_Key_Pair, server: Kx_Public_Key) -> Kx_Session_Keys, ok: bool {
    ensure_initialized();
    keys: Kx_Session_Keys;
    if C.crypto_kx_client_session_keys(keys.receive.data, keys.transmit.data, client.public_key.data, client.secret_key.data, server.data) != 0 {
        return .{}, false;
    }
    return keys, true;
} @UseResult

// The server's session keys, from its key pair and the client's public key (`crypto_kx_server_session_keys`). Fails
// for a client key that isn't acceptable.
kx_server_session_keys :: (server: Kx_Key_Pair, client: Kx_Public_Key) -> Kx_Session_Keys, ok: bool {
    ensure_initialized();
    keys: Kx_Session_Keys;
    if C.crypto_kx_server_session_keys(keys.receive.data, keys.transmit.data, server.public_key.data, server.secret_key.data, client.data) != 0 {
        return .{}, false;
    }
    return keys, true;
} @UseResult

// ---- Hashing: BLAKE2b ------------------------------------------------------------------------------------------

// A 32-byte BLAKE2b digest, what [blake2b] gives by default.
Blake2b_Digest :: [32] u8;

// A key for [blake2b], which then gives a message authentication code.
Blake2b_Key :: [32] u8;
// The shortest and longest digests and keys BLAKE2b allows, in bytes.
BLAKE2B_BYTES_MIN :: 16;
BLAKE2B_BYTES_MAX :: 64;
BLAKE2B_KEY_BYTES_MIN :: 16;
BLAKE2B_KEY_BYTES_MAX :: 64;

// The 32-byte BLAKE2b digest of `data` (libsodium's `crypto_generichash`). Works at compile time where the shared
// build is present (see the README).
//
// ```jai
// assert(encode_hex(blake2b("")) == "0e5751c026e543b2e8ab2eb06099daa1d1e5df47778f7787faab45cdf12fe3a8");
// ```
blake2b :: (data: $T) -> Blake2b_Digest #modify {
    return bytes_only("blake2b", T);
} {
    d := as_bytes(data);
    ensure_initialized();
    digest: Blake2b_Digest;
    C.crypto_generichash(digest.data, digest.count, d.data, cast(u64) d.count, null, 0);
    return digest;
} @UseResult

// The 32-byte keyed BLAKE2b of `data`: a message authentication code. Compare codes with [constant_time_equal].
blake2b :: (data: $T, key: Blake2b_Key) -> Blake2b_Digest #modify {
    return bytes_only("blake2b", T);
} {
    d := as_bytes(data);
    ensure_initialized();
    digest: Blake2b_Digest;
    C.crypto_generichash(digest.data, digest.count, d.data, cast(u64) d.count, key.data, key.count);
    return digest;
} @UseResult

// BLAKE2b of `data` with a digest the length of `out`, from [BLAKE2B_BYTES_MIN] to [BLAKE2B_BYTES_MAX], and an
// optional key from [BLAKE2B_KEY_BYTES_MIN] to [BLAKE2B_KEY_BYTES_MAX] bytes. Fails for other lengths.
//
// ```jai
// digest: [64] u8;
// assert(blake2b_into(digest, "abc")); // RFC 7693, appendix A
// assert(encode_hex(digest) == "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
// ```
blake2b_into :: (out: [] u8, data: $T, key: [] u8 = .[]) -> ok: bool #modify {
    return bytes_only("blake2b_into", T);
} {
    d := as_bytes(data);
    if out.count < BLAKE2B_BYTES_MIN || out.count > BLAKE2B_BYTES_MAX return false;
    if key.count && (key.count < BLAKE2B_KEY_BYTES_MIN || key.count > BLAKE2B_KEY_BYTES_MAX) return false;
    ensure_initialized();
    return C.crypto_generichash(out.data, cast(u64) out.count, d.data, cast(u64) d.count, ifx key.count then key.data else null, cast(u64) key.count) == 0;
}

// BLAKE2b over data that arrives in pieces: [init], any number of [update], then [finalize]. A zero value works, and
// gives an unkeyed 32-byte digest. It holds the key, if any: `secure_zero(*hasher)` to drop one without finishing.
//
// ```jai
// h: Blake2b_Hasher;
// update(*h, "hello ");
// update(*h, "world");
// assert(constant_time_equal(finalize(*h), blake2b("hello world")));
// ```
Blake2b_Hasher :: struct {
    state: C.crypto_generichash_blake2b_state;
    length: int;
    started: bool;
}

// Starts or restarts a hasher, for a digest of `length` bytes, from [BLAKE2B_BYTES_MIN] to [BLAKE2B_BYTES_MAX], with an
// optional key of [BLAKE2B_KEY_BYTES_MIN] to [BLAKE2B_KEY_BYTES_MAX] bytes. Fails for other lengths, leaving it zero.
init :: (hasher: *Blake2b_Hasher, length := 32, key: [] u8 = .[]) -> ok: bool {
    hasher.* = .{};
    if length < BLAKE2B_BYTES_MIN || length > BLAKE2B_BYTES_MAX return false;
    if key.count && (key.count < BLAKE2B_KEY_BYTES_MIN || key.count > BLAKE2B_KEY_BYTES_MAX) return false;
    ensure_initialized();
    if C.crypto_generichash_init(*hasher.state, ifx key.count then key.data else null, cast(u64) key.count, cast(u64) length) != 0 return false;
    hasher.length = length;
    hasher.started = true;
    return true;
}

// Adds `data` to what a hasher has seen.
update :: (hasher: *Blake2b_Hasher, data: $T) #modify {
    return bytes_only("update", T);
} {
    if !hasher.started init(hasher);
    d := as_bytes(data);
    C.crypto_generichash_update(*hasher.state, d.data, cast(u64) d.count);
}

// The digest of everything given to [update], from `context.allocator`, of the length chosen in [init] (32 bytes by
// default). Leaves the hasher wiped and zero, ready to start again.
finalize :: (hasher: *Blake2b_Hasher) -> [] u8 {
    if !hasher.started init(hasher);
    result := NewArray(hasher.length, u8, false);
    C.crypto_generichash_final(*hasher.state, result.data, cast(u64) result.count);
    C.sodium_memzero(hasher, size_of(Blake2b_Hasher));
    return result;
} @UseResult

// ---- Passwords: Argon2id ---------------------------------------------------------------------------------------

// How hard [hash_password] and [derive_key_from_password] make each guess for an attacker, and so for you: libsodium's
// presets for Argon2id. For custom limits, pass a [Password_Limits] instead.
Password_Cost :: enum u8 {
    INTERACTIVE; // 64 MiB and 2 passes: logins on a server, about 0.1 s here
    MODERATE; // 256 MiB and 3 passes: about 0.5 s
    SENSITIVE; // 1 GiB and 4 passes: keys for very sensitive data, several seconds
}

// Argon2id's work limits: the number of passes over memory, and the memory in bytes.
Password_Limits :: struct {
    passes: int;
    memory: int;
}

// The limits a [Password_Cost] stands for.
password_limits :: (cost: Password_Cost) -> Password_Limits {
    if cost == {
        case .MODERATE; return .{ C.crypto_pwhash_argon2id_OPSLIMIT_MODERATE, C.crypto_pwhash_argon2id_MEMLIMIT_MODERATE };
        case .SENSITIVE; return .{ C.crypto_pwhash_argon2id_OPSLIMIT_SENSITIVE, C.crypto_pwhash_argon2id_MEMLIMIT_SENSITIVE };
    }
    return .{ C.crypto_pwhash_argon2id_OPSLIMIT_INTERACTIVE, C.crypto_pwhash_argon2id_MEMLIMIT_INTERACTIVE };
} @UseResult

// A salt for [derive_key_from_password]. Choose one at random, with `random_bytes(Password_Salt)`, and store it with
// what you encrypt.
Password_Salt :: [16] u8;

// Hashes a password for storage, with Argon2id and a random salt (`crypto_pwhash_str`). The result, from
// `context.allocator`, is printable text holding the salt and the limits, such as "$argon2id$v=19$m=65536,t=2,p=1$...".
// Check a password against it with [verify_password]. Fails when the memory can't be had. Refuses to run at compile
// time.
//
// ```jai
// stored, ok := hash_password("correct horse battery staple");
// assert(ok && verify_password(stored, "correct horse battery staple"));
// assert(!verify_password(stored, "Tr0ub4dor&3"));
// ```
hash_password :: (password: string, cost := Password_Cost.INTERACTIVE) -> string, ok: bool {
    result, ok := hash_password(password, password_limits(cost));
    return result, ok;
} @UseResult

// Hashes a password for storage, with custom limits.
hash_password :: (password: string, limits: Password_Limits) -> string, ok: bool {
    refuse_at_compile_time("hash_password");
    if !limits_ok(limits) return "", false;
    ensure_initialized();
    buffer: [C.crypto_pwhash_argon2id_STRBYTES] u8;
    if C.crypto_pwhash_argon2id_str(buffer.data, password.data, cast(u64) password.count, cast(u64) limits.passes, cast(u64) limits.memory) != 0 {
        return "", false;
    }
    return copy_string(to_string(buffer.data)), true;
} @UseResult

// True if `password` is the one [hash_password] hashed to `stored`. Takes as long as hashing did. False for anything
// that isn't such a hash.
verify_password :: (stored: string, password: string) -> bool {
    ensure_initialized();
    return C.crypto_pwhash_argon2id_str_verify(temp_c_string(stored), password.data, cast(u64) password.count) == 0;
} @UseResult

// True if `stored` wasn't hashed with these limits, so should be replaced by a new [hash_password] of the password
// when the user next logs in. Also true for anything that isn't an Argon2id hash.
password_needs_rehash :: (stored: string, cost := Password_Cost.INTERACTIVE) -> bool {
    return password_needs_rehash(stored, password_limits(cost));
} @UseResult

// True if `stored` wasn't hashed with these custom limits.
password_needs_rehash :: (stored: string, limits: Password_Limits) -> bool {
    if !limits_ok(limits) return true;
    ensure_initialized();
    return C.crypto_pwhash_argon2id_str_needs_rehash(temp_c_string(stored), cast(u64) limits.passes, cast(u64) limits.memory) != 0;
} @UseResult

// A key of `length` bytes (at least 16) derived from a password with Argon2id (`crypto_pwhash`), from
// `context.allocator`. The same password, salt and limits always give the same key. Fails when the memory can't be
// had, or for limits or a length out of range.
//
// ```jai
// salt := random_bytes(Password_Salt);
// key, ok := derive_key_from_password("hunter2", salt, 32, Password_Limits.{ passes = 1, memory = 8 * 1024 * 1024 });
// assert(ok && key.count == 32);
// ```
derive_key_from_password :: (password: string, salt: Password_Salt, length: int, cost := Password_Cost.INTERACTIVE) -> [] u8, ok: bool {
    result, ok := derive_key_from_password(password, salt, length, password_limits(cost));
    return result, ok;
} @UseResult

// A key derived from a password with custom limits.
derive_key_from_password :: (password: string, salt: Password_Salt, length: int, limits: Password_Limits) -> [] u8, ok: bool {
    if !limits_ok(limits) || length < C.crypto_pwhash_argon2id_BYTES_MIN return .[], false;
    ensure_initialized();
    result := NewArray(length, u8, false);
    if C.crypto_pwhash_argon2id(result.data, cast(u64) length, password.data, cast(u64) password.count, salt.data,
        cast(u64) limits.passes, cast(u64) limits.memory, C.crypto_pwhash_argon2id_ALG_ARGON2ID13) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// ---- Key derivation --------------------------------------------------------------------------------------------

// A master key for [derive_subkey]. Make one with `random_bytes(Kdf_Key)`.
Kdf_Key :: [32] u8;

// Subkey number `id` of `key`, `length` bytes from 16 to 64, for the purpose named by `context`: exactly 8 characters,
// such as "Messages" (`crypto_kdf_derive_from_key`, BLAKE2b). Different ids or contexts give unrelated keys, and none
// reveals the master key. From `context.allocator`. Fails for a context that isn't 8 bytes, or another length.
//
// ```jai
// master := random_bytes(Kdf_Key);
// a, ok := derive_subkey(master, 1, "Messages");
// b, ok2 := derive_subkey(master, 2, "Messages");
// assert(ok && ok2 && a.count == 32 && !constant_time_equal(a, b));
// ```
derive_subkey :: (key: Kdf_Key, id: u64, context_label: string, length := 32) -> [] u8, ok: bool {
    if context_label.count != C.crypto_kdf_CONTEXTBYTES return .[], false;
    if length < C.crypto_kdf_BYTES_MIN || length > C.crypto_kdf_BYTES_MAX return .[], false;
    ensure_initialized();
    label: [C.crypto_kdf_CONTEXTBYTES] u8;
    memcpy(label.data, context_label.data, label.count);
    result := NewArray(length, u8, false);
    if C.crypto_kdf_derive_from_key(result.data, cast(u64) length, id, label.data, key.data) != 0 {
        array_free(result);
        return .[], false;
    }
    return result, true;
} @UseResult

// ---- Internals -------------------------------------------------------------------------------------------------

#scope_file

initialized: bool;

// Runs sodium_init once. It's safe to race: libsodium takes a lock and does the work once, and later calls return 1.
ensure_initialized :: () #expand {
    if !atomic_read(*initialized) {
        status := C.sodium_init();
        assert(status >= 0, "sodium: sodium_init failed, so libsodium can't run safely");
        atomic_write(*initialized, true);
    }
}

// Stops compile-time code from making secrets, which would end up as constants in the executable.
refuse_at_compile_time :: (name: string) #expand {
    if #compile_time {
        assert(false, "sodium.%: refusing to make random values at compile time, where a key or nonce would be built into the executable for everyone to share; call it at run time", name);
        exit(1); // in case assertions are off
    }
}

// True for the types this module takes as bytes: string, and arrays and slices of u8.
is_bytes :: (T: Type) -> bool {
    if T == string return true;
    info := cast(*Type_Info) T;
    if info.type != .ARRAY return false;
    return (cast(*Type_Info_Array) info).element_type == type_info(u8);
}

bytes_only :: (name: string, types: ..Type) -> bool, string {
    for types if !is_bytes(it) {
        return false, tprint("sodium.%: takes a string, or an array or slice of u8, not a %", name, it);
    }
    return true, "";
}

as_bytes :: (x: $T) -> [] u8 #expand {
    #if T == string return cast([] u8) x;
    else return x;
}

is_key_pair :: (T: Type, name: string) -> bool, string {
    if T == Box_Key_Pair || T == Ed25519_Key_Pair || T == Kx_Key_Pair return true, "";
    return false, tprint("sodium.%: makes a Box_Key_Pair, Ed25519_Key_Pair or Kx_Key_Pair, not a %", name, T);
}

limits_ok :: (limits: Password_Limits) -> bool {
    return limits.passes >= C.crypto_pwhash_argon2id_OPSLIMIT_MIN && limits.passes <= C.crypto_pwhash_argon2id_OPSLIMIT_MAX
        && limits.memory >= C.crypto_pwhash_argon2id_MEMLIMIT_MIN && cast(u64) limits.memory <= C.crypto_pwhash_argon2id_MEMLIMIT_MAX;
}

Aead_Encrypt :: #type (c: *u8, clen_p: *u64, m: *u8, mlen: u64, ad: *u8, adlen: u64, nsec: *u8, npub: *u8, k: *u8) -> s32 #c_call;
Aead_Decrypt :: #type (m: *u8, mlen_p: *u64, nsec: *u8, c: *u8, clen: u64, ad: *u8, adlen: u64, npub: *u8, k: *u8) -> s32 #c_call;

aead_encrypt :: (f: Aead_Encrypt, m: [] u8, ad: [] u8, nonce: *u8, key: *u8) -> [] u8 {
    ensure_initialized();
    result := NewArray(m.count + AEAD_TAG_BYTES, u8, false);
    written: u64;
    f(result.data, *written, m.data, cast(u64) m.count, ad.data, cast(u64) ad.count, null, nonce, key);
    result.count = cast(int) written;
    return result;
}

aead_decrypt :: (f: Aead_Decrypt, c: [] u8, ad: [] u8, nonce: *u8, key: *u8) -> [] u8, bool {
    if c.count < AEAD_TAG_BYTES return .[], false;
    ensure_initialized();
    result := NewArray(c.count - AEAD_TAG_BYTES, u8, false);
    written: u64;
    if f(result.data, *written, null, c.data, cast(u64) c.count, ad.data, cast(u64) ad.count, nonce, key) != 0 {
        array_free(result);
        return .[], false;
    }
    result.count = cast(int) written;
    return result, true;
}

secretstream_push :: (e: *Secretstream_Encryptor, m: [] u8, tag: Secretstream_Tag, ad: [] u8) -> [] u8, bool {
    if !e.open || e.finished return .[], false;
    result := NewArray(m.count + SECRETSTREAM_OVERHEAD_BYTES, u8, false);
    written: u64;
    if C.crypto_secretstream_xchacha20poly1305_push(*e.state, result.data, *written, m.data, cast(u64) m.count, ad.data, cast(u64) ad.count, cast(u8) tag) != 0 {
        array_free(result);
        return .[], false;
    }
    if tag == .FINAL e.finished = true;
    result.count = cast(int) written;
    return result, true;
}

secretstream_pull :: (d: *Secretstream_Decryptor, c: [] u8, ad: [] u8) -> [] u8, Secretstream_Tag, bool {
    if !d.open || d.finished || c.count < SECRETSTREAM_OVERHEAD_BYTES return .[], .MESSAGE, false;
    result := NewArray(c.count - SECRETSTREAM_OVERHEAD_BYTES, u8, false);
    written: u64;
    tag: u8;
    if C.crypto_secretstream_xchacha20poly1305_pull(*d.state, result.data, *written, *tag, c.data, cast(u64) c.count, ad.data, cast(u64) ad.count) != 0 {
        array_free(result);
        return .[], .MESSAGE, false;
    }
    result.count = cast(int) written;
    if tag == cast(u8) Secretstream_Tag.FINAL d.finished = true;
    return result, cast(Secretstream_Tag) tag, true;
}
