// The wrapper's own promises: zero values, cleanup twice, wiping, refused arguments, random values, and the raw API.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sodium";
#scope_file
C :: #import "sodium/c";
#scope_export


version_matches_the_header :: (t: *Test) {
    expect_equal(sodium_version(), "1.0.22");
    expect_equal(sodium_version(), C.SODIUM_VERSION_STRING);
} @test

sizes_match_the_header :: (t: *Test) {
    expect_equal(size_of(Secretbox_Key), C.crypto_secretbox_KEYBYTES);
    expect_equal(size_of(Secretbox_Nonce), C.crypto_secretbox_NONCEBYTES);
    expect_equal(SECRETBOX_MAC_BYTES, C.crypto_secretbox_MACBYTES);
    expect_equal(size_of(Aead_Key), C.crypto_aead_xchacha20poly1305_ietf_KEYBYTES);
    expect_equal(size_of(Aead_Key), C.crypto_aead_chacha20poly1305_ietf_KEYBYTES);
    expect_equal(size_of(Xchacha20poly1305_Nonce), C.crypto_aead_xchacha20poly1305_ietf_NPUBBYTES);
    expect_equal(size_of(Chacha20poly1305_Nonce), C.crypto_aead_chacha20poly1305_ietf_NPUBBYTES);
    expect_equal(AEAD_TAG_BYTES, C.crypto_aead_xchacha20poly1305_ietf_ABYTES);
    expect_equal(size_of(Secretstream_Key), C.crypto_secretstream_xchacha20poly1305_KEYBYTES);
    expect_equal(size_of(Secretstream_Header), C.crypto_secretstream_xchacha20poly1305_HEADERBYTES);
    expect_equal(SECRETSTREAM_OVERHEAD_BYTES, C.crypto_secretstream_xchacha20poly1305_ABYTES);
    expect_equal(cast(u8) Secretstream_Tag.FINAL, C.crypto_secretstream_xchacha20poly1305_tag_final());
    expect_equal(cast(u8) Secretstream_Tag.REKEY, C.crypto_secretstream_xchacha20poly1305_tag_rekey());
    expect_equal(cast(u8) Secretstream_Tag.PUSH, C.crypto_secretstream_xchacha20poly1305_tag_push());
    expect_equal(size_of(Box_Public_Key), C.crypto_box_PUBLICKEYBYTES);
    expect_equal(size_of(Box_Secret_Key), C.crypto_box_SECRETKEYBYTES);
    expect_equal(size_of(Box_Nonce), C.crypto_box_NONCEBYTES);
    expect_equal(BOX_MAC_BYTES, C.crypto_box_MACBYTES);
    expect_equal(SEALED_BOX_OVERHEAD_BYTES, C.crypto_box_SEALBYTES);
    expect_equal(size_of(Ed25519_Public_Key), C.crypto_sign_PUBLICKEYBYTES);
    expect_equal(size_of(Ed25519_Secret_Key), C.crypto_sign_SECRETKEYBYTES);
    expect_equal(size_of(Ed25519_Signature), C.crypto_sign_BYTES);
    expect_equal(size_of(Kx_Session_Key), C.crypto_kx_SESSIONKEYBYTES);
    expect_equal(size_of(Kx_Public_Key), C.crypto_kx_PUBLICKEYBYTES);
    expect_equal(size_of(Password_Salt), C.crypto_pwhash_argon2id_SALTBYTES);
    expect_equal(size_of(Kdf_Key), C.crypto_kdf_KEYBYTES);
    expect_equal(BLAKE2B_BYTES_MIN, C.crypto_generichash_BYTES_MIN);
    expect_equal(BLAKE2B_BYTES_MAX, C.crypto_generichash_BYTES_MAX);
    expect_equal(BLAKE2B_KEY_BYTES_MIN, C.crypto_generichash_KEYBYTES_MIN);
    expect_equal(BLAKE2B_KEY_BYTES_MAX, C.crypto_generichash_KEYBYTES_MAX);
    // The wrapper's state structs are libsodium's, and the BLAKE2b state keeps its 64-byte alignment.
    h: Blake2b_Hasher;
    expect_equal((cast(u64) *h.state) % 64, 0);
    expect_equal(size_of(type_of(h.state)), C.crypto_generichash_statebytes());
} @test

random_values_differ :: (t: *Test) {
    push_allocator(temp);
    a := random_bytes(Secretbox_Key);
    b := random_bytes(Secretbox_Key);
    expect(!constant_time_equal(a, b), "two random keys were equal");
    expect(!is_all_zero(a));
    bytes := random_bytes(1000);
    expect_equal(bytes.count, 1000);
    // 1000 random bytes should take most of the 256 values.
    seen: [256] bool;
    for bytes seen[it] = true;
    distinct := 0;
    for seen if it distinct += 1;
    expect(distinct > 200, tprint("only % distinct values in 1000 random bytes", distinct));
    expect_equal(random_bytes(0).count, 0);
    for 1..1000 expect(random_uniform(10) < 10);
    expect_equal(random_uniform(1), 0);
    expect_equal(random_uniform(0), 0);
    p := generate_key_pair(Ed25519_Key_Pair);
    q := generate_key_pair(Ed25519_Key_Pair);
    expect(!constant_time_equal(p.public_key, q.public_key));
} @test

key_pairs_are_consistent :: (t: *Test) {
    push_allocator(temp);
    box := generate_key_pair(Box_Key_Pair);
    expect(constant_time_equal(box_public_key(box.secret_key), box.public_key));
    // libsodium's Ed25519 secret key is the seed followed by the public key.
    seed: [32] u8;
    for *seed it.* = cast(u8) (255 - it_index);
    ed := key_pair_from_seed(Ed25519_Key_Pair, seed);
    expect(constant_time_equal(array_view(ed.secret_key, 0, 32), seed));
    expect(constant_time_equal(array_view(ed.secret_key, 32, 32), ed.public_key));
    // The same seed gives the same pair for each kind; the kinds differ from one another.
    expect(constant_time_equal(key_pair_from_seed(Box_Key_Pair, seed).secret_key, key_pair_from_seed(Box_Key_Pair, seed).secret_key));
    expect(!constant_time_equal(key_pair_from_seed(Box_Key_Pair, seed).public_key, ed.public_key));
} @test

kx_rejects_bad_keys :: (t: *Test) {
    client := generate_key_pair(Kx_Key_Pair);
    // A small-order point (libsodium's kx.c test).
    small_order: Kx_Public_Key;
    bytes := u8.[0xe0, 0xeb, 0x7a, 0x7c, 0x3b, 0x41, 0xb8, 0xae, 0x16, 0x56, 0xe3, 0xfa, 0xf1, 0x9f, 0xc4, 0x6a,
                 0xda, 0x09, 0x8d, 0xeb, 0x9c, 0x32, 0xb1, 0xfd, 0x86, 0x62, 0x05, 0x16, 0x5f, 0x49, 0xb8, 0x00];
    memcpy(small_order.data, bytes.data, 32);
    keys, ok := kx_client_session_keys(client, small_order);
    expect(!ok);
    expect(is_all_zero(keys.receive) && is_all_zero(keys.transmit));
    _, ok = kx_server_session_keys(client, small_order);
    expect(!ok);
} @test

hashing_refuses_bad_lengths :: (t: *Test) {
    push_allocator(temp);
    short: [15] u8;
    long: [65] u8;
    fine: [16] u8;
    expect(!blake2b_into(short, "x"));
    expect(!blake2b_into(long, "x"));
    expect(blake2b_into(fine, "x"));
    key: [15] u8;
    expect(!blake2b_into(fine, "x", key));
    h: Blake2b_Hasher;
    expect(!init(*h, 15));
    expect(!init(*h, 32, key));
    expect(!h.started, "a refused init left a started hasher");
    // Keyed: the one-call and streaming forms agree, and the key matters.
    k: Blake2b_Key;
    for *k it.* = cast(u8) it_index;
    expect(init(*h, 32, k));
    update(*h, "message");
    expect(constant_time_equal(finalize(*h), blake2b("message", k)));
    expect(!constant_time_equal(blake2b("message", k), blake2b("message")));
} @test

hasher_zero_value_and_reuse :: (t: *Test) {
    push_allocator(temp);
    h: Blake2b_Hasher;
    // Nothing given: the empty input's digest.
    expect_equal(encode_hex(finalize(*h)), encode_hex(blake2b("")));
    // finalize wipes the hasher, so it starts again.
    k: Blake2b_Key;
    k[0] = 1;
    expect(init(*h, 64, k));
    update(*h, "abc");
    _ = finalize(*h);
    expect(is_all_zero((cast(*[size_of(Blake2b_Hasher)] u8) *h).*), "finalize left key material in the hasher");
    update(*h, "abc");
    expect(constant_time_equal(finalize(*h), blake2b("abc")));
    // Data of every kind the module takes.
    as_array := u8.[0x61, 0x62, 0x63];
    as_slice: [] u8 = as_array;
    dynamic: [..] u8;
    array_add(*dynamic, ..as_array);
    expect(constant_time_equal(blake2b(as_array), blake2b("abc")));
    expect(constant_time_equal(blake2b(as_slice), blake2b("abc")));
    expect(constant_time_equal(blake2b(dynamic), blake2b("abc")));
} @test

secretstream_zero_value_and_close_twice :: (t: *Test) {
    push_allocator(temp);
    e: Secretstream_Encryptor;
    _, ok := encrypt(*e, "x");
    expect(!ok, "a zero encryptor encrypted");
    expect(!rekey(*e));
    d: Secretstream_Decryptor;
    _, _, ok = decrypt(*d, "0123456789abcdefghij");
    expect(!ok, "a zero decryptor decrypted");
    close(*e);
    close(*e);
    close(*d);
    close(*d);

    key := random_bytes(Secretstream_Key);
    opened, header := open_secretstream_encryptor(key);
    _, ok = encrypt(*opened, "x");
    expect(ok);
    close(*opened);
    // close wipes the key and state.
    expect(is_all_zero((cast(*[size_of(Secretstream_Encryptor)] u8) *opened).*));
    _, ok = encrypt(*opened, "x");
    expect(!ok, "a closed encryptor encrypted");
    close(*opened);
    // Too short to be a message.
    reader, ok2 := open_secretstream_decryptor(key, header);
    defer close(*reader);
    expect(ok2);
    _, _, ok = decrypt(*reader, "short");
    expect(!ok);
} @test

guarded_buffer_lifecycle :: (t: *Test) {
    zero: Guarded_Buffer;
    expect(!protect(*zero, .READ_ONLY));
    close(*zero);
    close(*zero);

    buffer, ok := make_guarded_buffer(100);
    expect(ok && buffer.bytes.count == 100);
    // sodium_malloc fills new memory with 0xdb, so reading it before writing shows garbage, not zeros or old data.
    all_filler := true;
    for buffer.bytes if it != 0xdb all_filler = false;
    expect(all_filler, "new guarded memory isn't sodium_malloc's filler");
    fill_random(buffer.bytes);
    expect(protect(*buffer, .READ_ONLY));
    expect(!is_all_zero(buffer.bytes));
    expect(protect(*buffer, .NO_ACCESS));
    expect(protect(*buffer, .READ_WRITE));
    secure_zero(buffer.bytes);
    expect(is_all_zero(buffer.bytes));
    expect(protect(*buffer, .NO_ACCESS));
    close(*buffer); // releases it even while inaccessible
    expect(buffer.bytes.data == null && buffer.bytes.count == 0);
    close(*buffer);

    empty, empty_ok := make_guarded_buffer(0);
    expect(empty_ok);
    close(*empty);
    _, negative := make_guarded_buffer(-1);
    expect(!negative);
} @test

// Not tested: that close wipes a guarded buffer. sodium_free overwrites the whole allocation with zeros and then
// unmaps its pages, so after close there is nothing left to read, and any attempt crashes, by design.

wiping :: (t: *Test) {
    pair := generate_key_pair(Box_Key_Pair);
    expect(!is_all_zero(pair.secret_key));
    secure_zero(*pair);
    expect(is_all_zero(pair.public_key) && is_all_zero(pair.secret_key));
    text := copy_string("password");
    defer free(text);
    secure_zero(cast([] u8) text);
    expect(is_all_zero(text));
    empty: [] u8;
    secure_zero(empty);
} @test

passwords :: (t: *Test) {
    push_allocator(temp);
    cheap :: Password_Limits.{ passes = 1, memory = 8 * 1024 * 1024 };
    stored, ok := hash_password("hunter2", cheap);
    expect(ok);
    expect(begins_with(stored, "$argon2id$v=19$m=8192,t=1,p=1$"), stored);
    expect(verify_password(stored, "hunter2"));
    expect(!verify_password(stored, "hunter3"));
    expect(!verify_password(stored, ""));
    expect(!verify_password("not a hash", "hunter2"));
    expect(!verify_password("", "hunter2"));
    // A fresh salt each time.
    again, _ := hash_password("hunter2", cheap);
    expect(stored != again);
    expect(!password_needs_rehash(stored, cheap));
    expect(password_needs_rehash(stored, .INTERACTIVE));
    expect(password_needs_rehash("not a hash", cheap));

    // The presets are libsodium's.
    expect_equal(password_limits(.INTERACTIVE).memory, 64 * 1024 * 1024);
    expect_equal(password_limits(.MODERATE).memory, 256 * 1024 * 1024);
    expect_equal(password_limits(.SENSITIVE).memory, 1024 * 1024 * 1024);
    expect_equal(password_limits(.SENSITIVE).passes, 4);

    // Limits below Argon2id's floor, and keys too short, are refused.
    _, ok = hash_password("x", Password_Limits.{ passes = 0, memory = 8 * 1024 * 1024 });
    expect(!ok);
    _, ok = hash_password("x", Password_Limits.{ passes = 1, memory = 1024 });
    expect(!ok);
    salt: Password_Salt;
    _, ok = derive_key_from_password("x", salt, 15, cheap);
    expect(!ok);
    a, ok_a := derive_key_from_password("x", salt, 32, cheap);
    salt[0] = 1;
    b, ok_b := derive_key_from_password("x", salt, 32, cheap);
    expect(ok_a && ok_b && !constant_time_equal(a, b));
} @test

subkeys :: (t: *Test) {
    push_allocator(temp);
    key: Kdf_Key;
    _, ok := derive_subkey(key, 1, "short");
    expect(!ok, "a 5-byte context was accepted");
    _, ok = derive_subkey(key, 1, "too long!");
    expect(!ok);
    _, ok = derive_subkey(key, 1, "Messages", 15);
    expect(!ok);
    _, ok = derive_subkey(key, 1, "Messages", 65);
    expect(!ok);
    a, _ := derive_subkey(key, 1, "Messages");
    b, _ := derive_subkey(key, 1, "Messagez");
    expect(!constant_time_equal(a, b));
} @test

codecs_refuse_bad_input :: (t: *Test) {
    push_allocator(temp);
    _, ok := decode_hex("zz");
    expect(!ok);
    _, ok = decode_hex("abc");
    expect(!ok);
    _, ok = decode_hex("ab cd");
    expect(!ok);
    bytes, ok2 := decode_hex("ab cd", " ");
    expect(ok2 && bytes.count == 2);
    empty, ok3 := decode_hex("");
    expect(ok3 && empty.count == 0);
    _, ok = decode_base64("Zm9v!");
    expect(!ok);
    _, ok = decode_base64("Zm9vYg"); // padding missing
    expect(!ok);
    plain, ok4 := decode_base64("Zm9vYg", .ORIGINAL_NO_PADDING);
    expect(ok4 && cast(string) plain == "foob");
    _, ok = decode_base64("-_8=", .ORIGINAL);
    expect(!ok, "URL-safe characters were accepted as the original alphabet");
    url, ok5 := decode_base64("-_8=", .URLSAFE);
    expect(ok5 && url.count == 2 && url[0] == 0xfb && url[1] == 0xff);
    wrapped, ok6 := decode_base64("Zm9v\nYmFy", ignore = "\n");
    expect(ok6 && cast(string) wrapped == "foobar");
} @test

errors_leave_nothing_to_free :: (t: *Test) {
    // Failed calls return empty results and allocate nothing; jacket's leak check would catch it otherwise.
    key: Secretbox_Key;
    nonce: Secretbox_Nonce;
    garbage: [40] u8;
    plain, ok := secretbox_decrypt(garbage, nonce, key);
    expect(!ok && plain.count == 0 && plain.data == null);
    aead_key: Aead_Key;
    xnonce: Xchacha20poly1305_Nonce;
    plain, ok = xchacha20poly1305_decrypt(garbage, xnonce, aead_key);
    expect(!ok && plain.count == 0);
    _, ok = decode_hex("xyz");
    expect(!ok);
} @test

// The two sources of randomness are C globals, which the raw module declares by hand.
raw_randomness_can_be_chosen :: (t: *Test) {
    C.randombytes_set_implementation(*C.randombytes_internal_implementation);
    expect_equal(to_string(C.randombytes_implementation_name()), "internal");
    C.randombytes_set_implementation(*C.randombytes_sysrandom_implementation);
    expect_equal(to_string(C.randombytes_implementation_name()), "sysrandom");
    bytes: [32] u8;
    C.randombytes_buf(bytes.data, bytes.count);
    zeros := 0;
    for bytes if !it zeros += 1;
    expect(zeros < 16);
} @test
