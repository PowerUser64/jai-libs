// Published test vectors, checked through this module's API. Each comes from outside the binding: the RFCs and
// drafts named, NaCl's own tests (which libsodium carries in test/default), and BLAKE2's and libsodium's known-answer
// tests. Where libsodium's expected output is used, it's its test/default/<name>.exp, as shipped in 1.0.22.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sodium";
#scope_file
C :: #import "sodium/c";
#scope_export


// Hex to bytes, for writing vectors; fails the test on a typo.
hex :: (text: string, ignore := "", loc := #caller_location) -> [] u8 {
    bytes, ok := decode_hex(text, ignore);
    assert(ok, "bad hex in a test vector at %:%", loc.fully_pathed_filename, loc.line_number);
    return bytes;
}

// `bytes` as a fixed-size array, such as a key.
fixed :: ($T: Type, bytes: [] u8, loc := #caller_location) -> T {
    result: T;
    assert(bytes.count == result.count, "% bytes for a % at line %", bytes.count, T, loc.line_number);
    memcpy(result.data, bytes.data, result.count);
    return result;
}

// RFC 8439 section 2.8.2, and draft-irtf-cfrg-xchacha-03 appendix A.3.1.
SUNSCREEN :: "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
KEY_80_9F :: "808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f";
AAD_8439 :: "50515253c0c1c2c3c4c5c6c7";

rfc_8439_chacha20_poly1305 :: (t: *Test) {
    push_allocator(temp);
    key := fixed(Aead_Key, hex(KEY_80_9F));
    nonce := fixed(Chacha20poly1305_Nonce, hex("070000004041424344454647"));
    want := hex(#string END
d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b6116
1ae10b594f09e26a7e902ecbd0600691
END, ignore = "\n");
    got := chacha20poly1305_encrypt(SUNSCREEN, nonce, key, hex(AAD_8439));
    expect_equal(encode_hex(got), encode_hex(want));
    plain, ok := chacha20poly1305_decrypt(want, nonce, key, hex(AAD_8439));
    expect(ok);
    expect_equal(cast(string) plain, SUNSCREEN);
} @test

xchacha20_poly1305_draft_a_3_1 :: (t: *Test) {
    push_allocator(temp);
    key := fixed(Aead_Key, hex(KEY_80_9F));
    nonce := fixed(Xchacha20poly1305_Nonce, hex("404142434445464748494a4b4c4d4e4f5051525354555657"));
    want := hex(#string END
bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b4522f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff921f9664c97637da9768812f615c68b13b52e
c0875924c1c7987947deafd8780acf49
END, ignore = "\n");
    got := xchacha20poly1305_encrypt(SUNSCREEN, nonce, key, hex(AAD_8439));
    expect_equal(encode_hex(got), encode_hex(want));
    plain, ok := xchacha20poly1305_decrypt(want, nonce, key, hex(AAD_8439));
    expect(ok);
    expect_equal(cast(string) plain, SUNSCREEN);
} @test

// RFC 7748 section 6.1: Alice's and Bob's X25519 keys, and their shared secret.
ALICE_SECRET :: "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a";

ALICE_PUBLIC :: "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a";
BOB_SECRET :: "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb";
BOB_PUBLIC :: "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f";

rfc_7748_x25519 :: (t: *Test) {
    push_allocator(temp);
    expect_equal(encode_hex(box_public_key(fixed(Box_Secret_Key, hex(ALICE_SECRET)))), ALICE_PUBLIC);
    expect_equal(encode_hex(box_public_key(fixed(Box_Secret_Key, hex(BOB_SECRET)))), BOB_PUBLIC);
    // The shared secret itself is low-level, so it's only in the raw API.
    shared: [32] u8;
    expect_equal(C.crypto_scalarmult(shared.data, hex(ALICE_SECRET).data, hex(BOB_PUBLIC).data), 0);
    expect_equal(encode_hex(shared), "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
    expect_equal(C.crypto_scalarmult(shared.data, hex(BOB_SECRET).data, hex(ALICE_PUBLIC).data), 0);
    expect_equal(encode_hex(shared), "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
} @test

// NaCl's secretbox and box tests (tests/secretbox.c and tests/box.c in NaCl; secretbox.exp and box.exp in libsodium).
// The box uses RFC 7748's keys, and its shared key is the secretbox key, so both give the same ciphertext.
NACL_KEY :: "1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389";

NACL_NONCE :: "69696ee955b62b73cd62bda875fc73d68219e0036b7a0b37";
NACL_MESSAGE :: "be075fc53c81f2d5cf141316ebeb0c7b5228c52a4c62cbd44b66849b64244ffce5ecbaaf33bd751a1ac728d45e6c61296cdc3c01233561f41db66cce314adb310e3be8250c46f06dceea3a7fa1348057e2f6556ad6b1318a024a838f21af1fde048977eb48f59ffd4924ca1c60902e52f0a089bc76897040e082f937763848645e0705";
NACL_CIPHERTEXT :: "f3ffc7703f9400e52a7dfb4b3d3305d98e993b9f48681273c29650ba32fc76ce48332ea7164d96a4476fb8c531a1186ac0dfc17c98dce87b4da7f011ec48c97271d2c20f9b928fe2270d6fb863d51738b48eeee314a7cc8ab932164548e526ae90224368517acfeabd6bb3732bc0e9da99832b61ca01b6de56244a9e88d5f9b37973f622a43d14a6599b1f654cb45a74e355a5";

nacl_secretbox :: (t: *Test) {
    push_allocator(temp);
    key := fixed(Secretbox_Key, hex(NACL_KEY));
    nonce := fixed(Secretbox_Nonce, hex(NACL_NONCE));
    message := hex(NACL_MESSAGE);
    want := hex(NACL_CIPHERTEXT);
    expect_equal(message.count, 131);
    expect_equal(encode_hex(secretbox_encrypt(message, nonce, key)), encode_hex(want));
    plain, ok := secretbox_decrypt(want, nonce, key);
    expect(ok);
    expect_equal(encode_hex(plain), encode_hex(message));
} @test

nacl_box :: (t: *Test) {
    push_allocator(temp);
    nonce := fixed(Box_Nonce, hex(NACL_NONCE));
    message := hex(NACL_MESSAGE);
    want := hex(NACL_CIPHERTEXT);
    got, ok := box_encrypt(message, nonce, fixed(Box_Public_Key, hex(BOB_PUBLIC)), fixed(Box_Secret_Key, hex(ALICE_SECRET)));
    expect(ok);
    expect_equal(encode_hex(got), encode_hex(want));
    plain, opened := box_decrypt(want, nonce, fixed(Box_Public_Key, hex(ALICE_PUBLIC)), fixed(Box_Secret_Key, hex(BOB_SECRET)));
    expect(opened);
    expect_equal(encode_hex(plain), encode_hex(message));
} @test

// RFC 8032 section 7.1, tests 1 to 3: the private key is the seed.
rfc_8032_ed25519 :: (t: *Test) {
    push_allocator(temp);
    Case :: struct {
        seed: string;
        public_key: string;
        message: string;
        signature: string;
    }
    cases :: Case.[
        .{ "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
          "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
          "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b" },
        .{ "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
          "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72",
          "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00" },
        .{ "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7",
          "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82",
          "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a" },
    ];
    for cases {
        pair := key_pair_from_seed(Ed25519_Key_Pair, fixed([32] u8, hex(it.seed)));
        expect_equal(encode_hex(pair.public_key), it.public_key);
        message := hex(it.message);
        expect_equal(encode_hex(sign(message, pair.secret_key)), it.signature);
        signature := fixed(Ed25519_Signature, hex(it.signature));
        expect(verify(signature, message, fixed(Ed25519_Public_Key, hex(it.public_key))));
    }
} @test

// RFC 7693 appendix A, and the empty input's BLAKE2b-512 from the BLAKE2 reference's known answers.
rfc_7693_blake2b :: (t: *Test) {
    push_allocator(temp);
    digest: [64] u8;
    expect(blake2b_into(digest, "abc"));
    expect_equal(encode_hex(digest), "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
    expect(blake2b_into(digest, ""));
    expect_equal(encode_hex(digest), "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce");
    // The same digest streamed in pieces.
    h: Blake2b_Hasher;
    expect(init(*h, 64));
    update(*h, "a");
    update(*h, "bc");
    expect_equal(encode_hex(finalize(*h)), "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
} @test

// The BLAKE2 reference's keyed known answers (blake2b-kat.txt), as in libsodium's generichash.c: key 00..3f, input
// 00..(n-1), 64-byte digests.
blake2b_keyed_known_answers :: (t: *Test) {
    push_allocator(temp);
    key := hex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f");
    wants :: string.[
        "10ebb67700b1868efb4417987acf4690ae9d972fb7a590c2f02871799aaa4786b5e996e8f0f4eb981fc214b005f42d2ff4233499391653df7aefcbc13fc51568",
        "961f6dd1e4dd30f63901690c512e78e4b45e4742ed197c3c5e45c549fd25f2e4187b0bc9fe30492b16b0d0bc4ef9b0f34c7003fac09a5ef1532e69430234cebd",
        "da2cfbe2d8409a0f38026113884f84b50156371ae304c4430173d08a99d9fb1b983164a3770706d537f49e0c916d9f32b95cc37a95b99d857436f0232c88a965",
        "33d0825dddf7ada99b0e7e307104ad07ca9cfd9692214f1561356315e784f3e5a17e364ae9dbb14cb2036df932b77f4b292761365fb328de7afdc6d8998f5fc1",
        "beaa5a3d08f3807143cf621d95cd690514d0b49efff9c91d24b59241ec0eefa5f60196d407048bba8d2146828ebcb0488d8842fd56bb4f6df8e19c4b4daab8ac",
    ];
    for want, length: wants {
        input: [8] u8;
        for *input it.* = cast(u8) it_index;
        digest: [64] u8;
        expect(blake2b_into(digest, array_view(input, 0, length), key));
        expect_equal(encode_hex(digest), want);
    }
} @test

// libsodium's kdf.exp: master key 00..1f, context "KDF test", 64-byte subkeys 0 and 1.
libsodium_kdf :: (t: *Test) {
    push_allocator(temp);
    key: Kdf_Key;
    for *key it.* = cast(u8) it_index;
    first, ok := derive_subkey(key, 0, "KDF test", 64);
    expect(ok);
    expect_equal(encode_hex(first), "a0c724404728c8bb95e5433eb6a9716171144d61efb23e74b873fcbeda51d8071b5d70aae12066dfc94ce943f145aa176c055040c3dd73b0a15e36254d450614");
    second, ok2 := derive_subkey(key, 1, "KDF test", 64);
    expect(ok2);
    expect_equal(encode_hex(second), "02507f144fa9bf19010bf7c70b235b4c2663cc00e074f929602a5e2c10a780757d2a3993d06debc378a90efdac196dd841817b977d67b786804f6d3cd585bab5");
} @test

// libsodium's kx.exp: a client key pair from the seed 00..1f.
libsodium_kx_seed :: (t: *Test) {
    push_allocator(temp);
    seed: [32] u8;
    for *seed it.* = cast(u8) it_index;
    client := key_pair_from_seed(Kx_Key_Pair, seed);
    expect_equal(encode_hex(client.public_key), "0e0216223f147143d32615a91189c288c1728cba3cc5f9f621b1026e03d83129");
    expect_equal(encode_hex(client.secret_key), "cb2f5160fc1f7e05a55ef49d340b48da2e5a78099d53393351cd579dd42503d6");
} @test

// libsodium's pwhash_argon2id.c, first vector of tv(): a 127-byte password, the first 16 bytes of the salt, 5 passes
// over 7256678 bytes, 155 bytes out. The expected output is the first line of pwhash_argon2id.exp.
libsodium_argon2id :: (t: *Test) {
    push_allocator(temp);
    password := hex(#string END
a347ae92bce9f80f6f595a4480fc9c2fe7e7d7148d371e9487d75f5c23008ffae065577a928febd9b1973a5a95073acdbeb6a030cfc0d79caa2dc5cd011cef02c08da232d76d52dfbca38ca8dcbd665b17d1665f7cf5fe59772ec909733b24de97d6f58d220b20c60d7c07ec1fd93c52c31020300c6c1facd77937a597c7a6
END, ignore = "\n");
    expect_equal(password.count, 127);
    salt := fixed(Password_Salt, array_view(hex("5541fbc995d5c197ba290346d2c559dedf405cf97e5f95482143202f9e74f5c2"), 0, 16));
    key, ok := derive_key_from_password(cast(string) password, salt, 155, Password_Limits.{ passes = 5, memory = 7256678 });
    expect(ok);
    expect_equal(encode_hex(key), "18acec5d6507739f203d1f5d9f1d862f7c2cdac4f19d2bdff64487e60d969e3ced615337b9eec6ac4461c6ca07f0939741e57c24d0005c7ea171a0ee1e7348249d135b38f222e4dad7b9a033ed83f5ca27277393e316582033c74affe2566a2bea47f91f0fd9fe49ece7e1f79f3ad6e9b23e0277c8ecc4b313225748dd2a80f5679534a0700e246a79a49b3f74eb89ec6205fe1eeb941c73b1fcf1");
} @test

// The Argon2 reference implementation's test.c: Argon2id, version 0x13, t=2, m=2^16 KiB, p=1, "password" with the
// salt "somesalt". Its encoded hash is checked here; RFC 9106's own vector needs a secret, associated data and four
// lanes, which libsodium's Argon2id API doesn't take.
argon2_reference_encoded_hash :: (t: *Test) {
    push_allocator(temp);
    stored :: "$argon2id$v=19$m=65536,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc";
    expect(verify_password(stored, "password"));
    expect(!verify_password(stored, "passwore"));
    // Its limits are exactly the INTERACTIVE preset's.
    expect(!password_needs_rehash(stored, .INTERACTIVE));
    expect(password_needs_rehash(stored, .MODERATE));
} @test

// RFC 4648 section 10, and hex.
rfc_4648_base64 :: (t: *Test) {
    push_allocator(temp);
    Case :: struct {
        text: string;
        base64: string;
    }
    cases :: Case.[.{ "", "" }, .{ "f", "Zg==" }, .{ "fo", "Zm8=" }, .{ "foo", "Zm9v" }, .{ "foob", "Zm9vYg==" }, .{ "fooba", "Zm9vYmE=" }, .{ "foobar", "Zm9vYmFy" }];
    for cases {
        expect_equal(encode_base64(it.text), it.base64);
        bytes, ok := decode_base64(it.base64);
        expect(ok);
        expect_equal(cast(string) bytes, it.text);
    }
    expect_equal(encode_base64(u8.[0xfb, 0xff], .URLSAFE), "-_8=");
    expect_equal(encode_base64(u8.[0xfb, 0xff], .ORIGINAL_NO_PADDING), "+/8");
    expect_equal(encode_hex("foobar"), "666f6f626172");
} @test
