// BLAKE3: a fast cryptographic hash, keyed MAC, key derivation function and extendable-output function.
//
// ```jai
// digest := hash("hello");
// assert(to_hex(digest) == "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f");
// ```
//
// One-shot procedures cover the common case; [Hasher] handles streaming and output of any length.
//
// Memory: BLAKE3 allocates nothing, neither from `malloc` nor `context.allocator`, and neither does this module, except
// for the temporary text from [to_hex].
//
// The raw C API is in [Blake3_C], the only name it adds to a plain import. `h.state` passes straight to it.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// The raw C API. `h.state` passes straight to it.
// The same module again, under a name for users. Importing it from outside, by another path, gives other types on the
// official compiler.
Blake3_C :: #import,file "c/module.jai";

// The size of a [Blake3_Key], in bytes.
BLAKE3_KEY_LEN :: C.KEY_LEN;
// The size of a [Blake3_Digest], in bytes.
BLAKE3_OUT_LEN :: C.OUT_LEN;

// A default-length (32 byte) BLAKE3 output. It prints as 32 numbers: use [to_hex] to show one.
Blake3_Digest :: [BLAKE3_OUT_LEN] u8;
// A key for [hash_keyed] and [init_keyed].
Blake3_Key :: [BLAKE3_KEY_LEN] u8;

// Hashes `data` in one call.
hash :: (data: string) -> Blake3_Digest {
    h: Hasher;
    init(*h);
    update(*h, data);
    return finalize(*h);
} @UseResult

// Hashes `data` in one call.
//
// ```jai
// bytes := u8.[1, 2, 3];
// assert(equal(hash(bytes), hash("\x01\x02\x03")));
// ```
hash :: (data: [] u8) -> Blake3_Digest {
    return hash(bytes_as_string(data));
} @UseResult

// Hashes `data` with a 32-byte secret key, giving a message authentication code.
// Compare the result with [equal], which takes the same time wherever the first difference is.
//
// ```jai
// key: Blake3_Key;
// for *key it.* = cast(u8) it_index;
// tag := hash_keyed(key, "a message");
// assert(equal(tag, hash_keyed(key, "a message")));
// assert(!equal(tag, hash_keyed(key, "another message")));
// ```
hash_keyed :: (key: Blake3_Key, data: string) -> Blake3_Digest {
    h: Hasher;
    init_keyed(*h, key);
    update(*h, data);
    return finalize(*h);
} @UseResult

// Hashes `data` with a 32-byte secret key. See the `string` form.
hash_keyed :: (key: Blake3_Key, data: [] u8) -> Blake3_Digest {
    return hash_keyed(key, bytes_as_string(data));
} @UseResult

// Derives a 32-byte key from secret `material`. `context_string` should be a hardcoded, globally unique string that
// names the application and purpose, such as "example.com 2026-01-01 session tokens v1".
//
// ```jai
// session := derive_key("example.com 2026 session tokens v1", "secret material");
// signing := derive_key("example.com 2026 signing keys v1", "secret material");
// assert(!equal(session, signing));
// ```
derive_key :: (context_string: string, material: string) -> Blake3_Digest {
    h: Hasher;
    init_derive_key(*h, context_string);
    update(*h, material);
    return finalize(*h);
} @UseResult

// Derives a 32-byte key from secret `material`. See the `string` form.
derive_key :: (context_string: string, material: [] u8) -> Blake3_Digest {
    return derive_key(context_string, bytes_as_string(material));
} @UseResult

// Incremental hashing state. Plain data: it needs no cleanup and can be copied to fork a computation.
//
// A zero `Hasher` is ready to use as a plain hash, so [init] is only needed to start one over. For a keyed hash or key
// derivation, call [init_keyed] or [init_derive_key] first.
//
// ```jai
// h: Hasher;
// update(*h, "hello ");
// update(*h, "world");
// assert(equal(finalize(*h), hash("hello world")));
// ```
//
// [finalize] does not consume the state, so more input may follow it.
//
// `h: Hasher = ---` is safe only with an `init` straight after it: memory that held another `Hasher` looks like one in
// progress. The same goes for raw calls: this module doesn't see a `C.hasher_init(*h.state)`, and starts `h` afresh on the
// next call to it, so once you've started one with raw calls, keep to raw calls.
Hasher :: struct {
    state: C.hasher;
    started: u32; // HASHER_STARTED once it's initialized. Private to this module.
}

// Starts `h` as a plain hash, forgetting anything it held.
init :: (h: *Hasher) {
    C.hasher_init(*h.state);
    h.started = HASHER_STARTED;
}

// Starts `h` as a keyed hash, forgetting anything it held.
init_keyed :: (h: *Hasher, key: Blake3_Key) {
    k := key;
    C.hasher_init_keyed(*h.state, k.data);
    h.started = HASHER_STARTED;
}

// Starts `h` for key derivation, forgetting anything it held. See [derive_key] about `context_string`.
init_derive_key :: (h: *Hasher, context_string: string) {
    C.hasher_init_derive_key_raw(*h.state, context_string.data, cast(u64) context_string.count);
    h.started = HASHER_STARTED;
}

// Adds input. Call it as often as you like: the size of the pieces makes no difference to the result.
update :: (h: *Hasher, data: string) {
    start_if_needed(h);
    C.hasher_update(*h.state, data.data, cast(u64) data.count);
}

// Adds input. See the `string` form.
update :: (h: *Hasher, data: [] u8) {
    start_if_needed(h);
    C.hasher_update(*h.state, data.data, cast(u64) data.count);
}

// Returns the default 32-byte output.
finalize :: (h: *Hasher) -> Blake3_Digest {
    start_if_needed(h);
    out: Blake3_Digest = ---;
    C.hasher_finalize(*h.state, out.data, BLAKE3_OUT_LEN);
    return out;
} @UseResult

// Fills `out` with extendable output of any length, starting `seek` bytes into the output stream. `seek` can't be negative.
//
// ```jai
// h: Hasher;
// update(*h, "hello");
// whole: [64] u8;
// finalize(*h, whole);
// tail: [32] u8;
// finalize(*h, tail, seek = 32);
// for tail assert(it == whole[32 + it_index]);
// ```
finalize :: (h: *Hasher, out: [] u8, seek: int = 0) {
    assert(seek >= 0, "blake3.finalize: seek can't be negative, and got %", seek);
    start_if_needed(h);
    C.hasher_finalize_seek(*h.state, cast(u64) seek, out.data, cast(u64) out.count);
}

// Returns to the state just after initialization, keeping any key or context.
//
// ```jai
// h: Hasher;
// update(*h, "junk");
// reset(*h);
// update(*h, "abc");
// assert(equal(finalize(*h), hash("abc")));
// ```
reset :: (h: *Hasher) {
    if h.started != HASHER_STARTED {
        init(h);
        return;
    }
    C.hasher_reset(*h.state);
}

// Lower-case hex of `bytes`, from temporary storage: it's display text. Use `copy_string` to keep it.
//
// ```jai
// bytes := u8.[0, 15, 255];
// assert(to_hex(bytes) == "000fff");
// ```
to_hex :: (bytes: [] u8) -> string {
    DIGITS :: "0123456789abcdef";
    out: string;
    out.count = bytes.count * 2;
    out.data = talloc(out.count);
    for bytes {
        out[it_index * 2] = DIGITS[it >> 4];
        out[it_index * 2 + 1] = DIGITS[it & 15];
    }
    return out;
} @UseResult

// Lower-case hex of a digest, from temporary storage. See the `[] u8` form.
to_hex :: (digest: Blake3_Digest) -> string {
    d := digest;
    view: [] u8 = d;
    return to_hex(view);
} @UseResult

// Compares in time independent of where the inputs differ. Use this to check a MAC.
equal :: (a: Blake3_Digest, b: Blake3_Digest) -> bool {
    difference: u8;
    for a difference |= it ^ b[it_index];
    return difference == 0;
} @UseResult

// The version of the C library, such as "1.8.9". The string is static: never free it.
//
// ```jai
// assert(blake3_version() == "1.8.9");
// ```
blake3_version :: () -> string {
    return to_string(C.version());
} @UseResult

#scope_file

// Not a bool, so that uninitialized memory is very unlikely to pass for a started Hasher.
HASHER_STARTED: u32 : 0xB1A4E301;

start_if_needed :: inline (h: *Hasher) {
    if h.started != HASHER_STARTED init(h);
}

bytes_as_string :: (data: [] u8) -> string {
    s: string;
    s.data = data.data;
    s.count = data.count;
    return s;
}
