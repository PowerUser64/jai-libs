// BLAKE3: a fast cryptographic hash, keyed MAC, key derivation function and extendable-output function.
//
//     #import "blake3";
//
//     digest := hash("hello");
//     print("%\n", to_hex(digest));
//
// One-shot procedures cover the common case; [Hasher] handles streaming and output of any length.
// The C API stays available as `C`, for example `C.version()`.

C :: #import,file "c.jai";

KEY_LEN :: C.KEY_LEN;
OUT_LEN :: C.OUT_LEN;

// A default-length (32 byte) BLAKE3 output.
Digest :: [OUT_LEN] u8;
// A key for [hash_keyed] and [Hasher.init_keyed].
Key :: [KEY_LEN] u8;

// Hashes `data` in one call.
hash :: (data: string) -> Digest {
    h: Hasher;
    init(*h);
    update(*h, data);
    return finalize(*h);
}

hash :: (data: [] u8) -> Digest {
    return hash(bytes_as_string(data));
}

// Hashes `data` with a 32-byte secret key, giving a message authentication code.
// Compare the result with [equal], which takes the same time wherever the first difference is.
hash_keyed :: (key: Key, data: string) -> Digest {
    h: Hasher;
    init_keyed(*h, key);
    update(*h, data);
    return finalize(*h);
}

hash_keyed :: (key: Key, data: [] u8) -> Digest {
    return hash_keyed(key, bytes_as_string(data));
}

// Derives a 32-byte key from secret `material`. `context` should be a hardcoded, globally unique string that
// names the application and purpose, such as "example.com 2026-01-01 session tokens v1".
derive_key :: (context_string: string, material: string) -> Digest {
    h: Hasher;
    init_derive_key(*h, context_string);
    update(*h, material);
    return finalize(*h);
}

derive_key :: (context_string: string, material: [] u8) -> Digest {
    return derive_key(context_string, bytes_as_string(material));
}

// Incremental hashing state. Plain data: it needs no cleanup and can be copied to fork a computation.
//
//     h: Hasher;
//     init(*h);
//     update(*h, "hello ");
//     update(*h, "world");
//     digest := finalize(*h);
//
// [finalize] does not consume the state, so more input may follow it.
Hasher :: struct {
    state: C.hasher;
}

init :: (h: *Hasher) {
    C.hasher_init(*h.state);
}

init_keyed :: (h: *Hasher, key: Key) {
    k := key;
    C.hasher_init_keyed(*h.state, k.data);
}

init_derive_key :: (h: *Hasher, context_string: string) {
    C.hasher_init_derive_key_raw(*h.state, context_string.data, cast(u64) context_string.count);
}

update :: (h: *Hasher, data: string) {
    C.hasher_update(*h.state, data.data, cast(u64) data.count);
}

update :: (h: *Hasher, data: [] u8) {
    C.hasher_update(*h.state, data.data, cast(u64) data.count);
}

// Returns the default 32-byte output.
finalize :: (h: *Hasher) -> Digest {
    out: Digest = ---;
    C.hasher_finalize(*h.state, out.data, OUT_LEN);
    return out;
}

// Fills `out` with extendable output of any length, starting `seek` bytes into the output stream.
finalize :: (h: *Hasher, out: [] u8, seek: u64 = 0) {
    C.hasher_finalize_seek(*h.state, seek, out.data, cast(u64) out.count);
}

// Returns to the state just after initialization, keeping any key or context.
reset :: (h: *Hasher) {
    C.hasher_reset(*h.state);
}

// Lower-case hex of `bytes`, from the temporary allocator. Use `copy_string` to keep it.
to_hex :: (bytes: [] u8) -> string {
    DIGITS :: "0123456789abcdef";
    out: string;
    out.count = bytes.count * 2;
    out.data = talloc(out.count);
    for bytes {
        out[it_index * 2]     = DIGITS[it >> 4];
        out[it_index * 2 + 1] = DIGITS[it & 15];
    }
    return out;
}

to_hex :: (digest: Digest) -> string {
    d := digest;
    view: [] u8 = d;
    return to_hex(view);
}

// Compares in time independent of where the inputs differ. Use this to check a MAC.
equal :: (a: Digest, b: Digest) -> bool {
    difference: u8;
    for a difference |= it ^ b[it_index];
    return difference == 0;
}

// The version of the C library, such as "1.8.9".
version :: () -> string {
    return to_string(C.version());
}

#scope_file

#import "Basic";

bytes_as_string :: (data: [] u8) -> string {
    s: string;
    s.data = data.data;
    s.count = data.count;
    return s;
}
