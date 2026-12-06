// Authentication: every change to a ciphertext, its tag, the key, the nonce or the additional data must be refused,
// and a signature must not verify for any other message.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sodium";


// Flips each bit of the first byte, and the low bit of every byte, of `sealed`, and counts how many of those changes
// `opens` still accepted. Each change is undone before the next.
accepted_changes :: (sealed: [] u8, state: *$S, opens: (sealed: [] u8, state: *S) -> bool) -> int {
    accepted := 0;
    for i: 0..sealed.count - 1 {
        for bit: 0..7 {
            if i > 0 && bit > 0 break;
            sealed[i] ^= cast(u8) (1 << bit);
            if opens(sealed, state) accepted += 1;
            sealed[i] ^= cast(u8) (1 << bit);
        }
    }
    return accepted;
}

// Fixed values, so failures repeat. Real code uses random_bytes for all of these.
test_key :: ($T: Type, start: u8) -> T {
    result: T;
    for *result it.* = start + cast(u8) it_index;
    return result;
}

secretbox_refuses_every_change :: (t: *Test) {
    push_allocator(temp);
    key := test_key(Secretbox_Key, 1);
    nonce := test_key(Secretbox_Nonce, 100);
    sealed := secretbox_encrypt("the quick brown fox", nonce, key);
    expect_equal(sealed.count, 19 + SECRETBOX_MAC_BYTES);

    opened, ok := secretbox_decrypt(sealed, nonce, key);
    expect(ok && cast(string) opened == "the quick brown fox");

    State :: struct {
        nonce: Secretbox_Nonce;
        key: Secretbox_Key;
    }
    state := State.{ nonce, key };
    opens :: (s: [] u8, state: *State) -> bool {
        _, ok := secretbox_decrypt(s, state.nonce, state.key);
        return ok;
    }
    // Every bit of the tag (bytes 0 to 15) and of the ciphertext.
    expect_equal(accepted_changes(sealed, *state, opens), 0);

    wrong_key := key;
    wrong_key[31] ^= 0x80;
    _, ok = secretbox_decrypt(sealed, nonce, wrong_key);
    expect(!ok, "a wrong key was accepted");
    wrong_nonce := nonce;
    wrong_nonce[0] ^= 1;
    _, ok = secretbox_decrypt(sealed, wrong_nonce, key);
    expect(!ok, "a wrong nonce was accepted");

    // Truncated, extended, empty.
    _, ok = secretbox_decrypt(array_view(sealed, 0, sealed.count - 1), nonce, key);
    expect(!ok);
    longer: [..] u8;
    array_add(*longer, ..sealed);
    array_add(*longer, 0);
    _, ok = secretbox_decrypt(longer, nonce, key);
    expect(!ok);
    _, ok = secretbox_decrypt("", nonce, key);
    expect(!ok);
    _, ok = secretbox_decrypt(array_view(sealed, 0, SECRETBOX_MAC_BYTES - 1), nonce, key);
    expect(!ok);
} @test

aeads_refuse_every_change :: (t: *Test) {
    push_allocator(temp);
    key := test_key(Aead_Key, 7);
    xnonce := test_key(Xchacha20poly1305_Nonce, 50);
    nonce := test_key(Chacha20poly1305_Nonce, 90);
    header :: "header v1";

    x := xchacha20poly1305_encrypt("secret payload", xnonce, key, header);
    c := chacha20poly1305_encrypt("secret payload", nonce, key, header);
    expect_equal(x.count, 14 + AEAD_TAG_BYTES);
    expect_equal(c.count, 14 + AEAD_TAG_BYTES);

    State :: struct {
        key: Aead_Key;
        xnonce: Xchacha20poly1305_Nonce;
        nonce: Chacha20poly1305_Nonce;
    }
    state := State.{ key, xnonce, nonce };
    opens_x :: (s: [] u8, state: *State) -> bool {
        _, ok := xchacha20poly1305_decrypt(s, state.xnonce, state.key, header);
        return ok;
    }
    opens_c :: (s: [] u8, state: *State) -> bool {
        _, ok := chacha20poly1305_decrypt(s, state.nonce, state.key, header);
        return ok;
    }
    expect(opens_x(x, *state) && opens_c(c, *state));
    expect_equal(accepted_changes(x, *state, opens_x), 0);
    expect_equal(accepted_changes(c, *state, opens_c), 0);

    _, ok := xchacha20poly1305_decrypt(x, xnonce, key, "header v2");
    expect(!ok, "changed additional data was accepted");
    _, ok = xchacha20poly1305_decrypt(x, xnonce, key);
    expect(!ok, "missing additional data was accepted");
    _, ok = chacha20poly1305_decrypt(c, nonce, key, "header v2");
    expect(!ok);
    wrong_key := key;
    wrong_key[0] ^= 1;
    _, ok = xchacha20poly1305_decrypt(x, xnonce, wrong_key, header);
    expect(!ok);
    _, ok = chacha20poly1305_decrypt(c, nonce, wrong_key, header);
    expect(!ok);
    wrong_xnonce := xnonce;
    wrong_xnonce[23] ^= 1;
    _, ok = xchacha20poly1305_decrypt(x, wrong_xnonce, key, header);
    expect(!ok);
    wrong_nonce := nonce;
    wrong_nonce[11] ^= 1;
    _, ok = chacha20poly1305_decrypt(c, wrong_nonce, key, header);
    expect(!ok);

    // No additional data, and an empty message.
    empty := xchacha20poly1305_encrypt("", xnonce, key);
    expect_equal(empty.count, AEAD_TAG_BYTES);
    plain, opened := xchacha20poly1305_decrypt(empty, xnonce, key);
    expect(opened && plain.count == 0);
    _, ok = xchacha20poly1305_decrypt(array_view(empty, 0, 15), xnonce, key);
    expect(!ok);
} @test

boxes_refuse_every_change :: (t: *Test) {
    push_allocator(temp);
    alice := key_pair_from_seed(Box_Key_Pair, test_key([32] u8, 1));
    bob := key_pair_from_seed(Box_Key_Pair, test_key([32] u8, 2));
    eve := key_pair_from_seed(Box_Key_Pair, test_key([32] u8, 3));
    nonce := test_key(Box_Nonce, 9);

    sealed, ok := box_encrypt("meet at noon", nonce, bob.public_key, alice.secret_key);
    expect(ok && sealed.count == 12 + BOX_MAC_BYTES);
    State :: struct {
        alice: Box_Key_Pair;
        bob: Box_Key_Pair;
        nonce: Box_Nonce;
    }
    state := State.{ alice, bob, nonce };
    opens :: (s: [] u8, state: *State) -> bool {
        _, ok := box_decrypt(s, state.nonce, state.alice.public_key, state.bob.secret_key);
        return ok;
    }
    expect(opens(sealed, *state));
    expect_equal(accepted_changes(sealed, *state, opens), 0);

    // Not from Eve, not for Eve.
    _, ok = box_decrypt(sealed, nonce, eve.public_key, bob.secret_key);
    expect(!ok);
    _, ok = box_decrypt(sealed, nonce, alice.public_key, eve.secret_key);
    expect(!ok);
    wrong_nonce := nonce;
    wrong_nonce[5] ^= 4;
    _, ok = box_decrypt(sealed, wrong_nonce, alice.public_key, bob.secret_key);
    expect(!ok);

    // A small-order point, which would make the shared secret zero, is refused (box.c in libsodium's tests).
    small_order: Box_Public_Key;
    _, ok = box_encrypt("x", nonce, small_order, alice.secret_key);
    expect(!ok, "an all-zero public key was accepted");

    anonymous, sealed_ok := sealed_box_encrypt("tip", bob.public_key);
    expect(sealed_ok && anonymous.count == 3 + SEALED_BOX_OVERHEAD_BYTES);
    state.bob = bob;
    opens_sealed :: (s: [] u8, state: *State) -> bool {
        _, ok := sealed_box_decrypt(s, state.bob);
        return ok;
    }
    expect(opens_sealed(anonymous, *state));
    expect_equal(accepted_changes(anonymous, *state, opens_sealed), 0);
    _, ok = sealed_box_decrypt(anonymous, eve);
    expect(!ok, "a sealed box opened for the wrong recipient");
    // Two sealed boxes of the same message differ: each has a fresh ephemeral key.
    again, _ := sealed_box_encrypt("tip", bob.public_key);
    expect(!constant_time_equal(anonymous, again));
} @test

signatures_reject_every_change :: (t: *Test) {
    push_allocator(temp);
    pair := key_pair_from_seed(Ed25519_Key_Pair, test_key([32] u8, 5));
    other := key_pair_from_seed(Ed25519_Key_Pair, test_key([32] u8, 6));
    message := "pay 100 to account 42";
    signature := sign(message, pair.secret_key);
    expect(verify(signature, message, pair.public_key));

    // Every change to the message.
    changed := copy_string(message);
    for i: 0..changed.count - 1 {
        changed[i] ^= 1;
        expect(!verify(signature, changed, pair.public_key), tprint("verified with byte % changed", i));
        changed[i] ^= 1;
    }
    expect(!verify(signature, "pay 100 to account 4", pair.public_key));
    expect(!verify(signature, "pay 100 to account 420", pair.public_key));
    // Every change to the signature.
    for i: 0..signature.count - 1 {
        bad := signature;
        bad[i] ^= 0x10;
        expect(!verify(bad, message, pair.public_key), tprint("verified with signature byte % changed", i));
    }
    expect(!verify(signature, message, other.public_key));
    zero: Ed25519_Signature;
    expect(!verify(zero, message, pair.public_key));
} @test

secretstream_detects_reordering_and_truncation :: (t: *Test) {
    push_allocator(temp);
    key := test_key(Secretstream_Key, 30);
    encryptor, header := open_secretstream_encryptor(key);
    defer close(*encryptor);
    one, ok1 := encrypt(*encryptor, "one");
    two, ok2 := encrypt(*encryptor, "two", .PUSH, "with data");
    three, ok3 := encrypt(*encryptor, "three", .FINAL);
    expect(ok1 && ok2 && ok3);
    expect_equal(one.count, 3 + SECRETSTREAM_OVERHEAD_BYTES);
    _, after_final := encrypt(*encryptor, "four");
    expect(!after_final, "encrypted after the final message");

    // In order, it all arrives.
    {
        d, ok := open_secretstream_decryptor(key, header);
        defer close(*d);
        expect(ok);
        text, tag, got := decrypt(*d, one);
        expect(got && cast(string) text == "one" && tag == .MESSAGE);
        text, tag, got = decrypt(*d, two, "with data");
        expect(got && cast(string) text == "two" && tag == .PUSH);
        expect(!d.finished);
        text, tag, got = decrypt(*d, three);
        expect(got && cast(string) text == "three" && tag == .FINAL && d.finished);
        _, _, got = decrypt(*d, three);
        expect(!got, "decrypted after the final message");
    }
    // Out of order, repeated, without its data, or changed: refused, and the stream can go on from where it was.
    {
        d, ok := open_secretstream_decryptor(key, header);
        defer close(*d);
        expect(ok);
        _, _, got := decrypt(*d, two, "with data");
        expect(!got, "a message was accepted out of order");
        _, _, got = decrypt(*d, one);
        expect(got);
        _, _, got = decrypt(*d, one);
        expect(!got, "a message was accepted twice");
        _, _, got = decrypt(*d, two);
        expect(!got, "a message was accepted without its additional data");
        bad := copy_string(cast(string) two,, temp);
        bad[bad.count - 1] ^= 1;
        _, _, got = decrypt(*d, bad, "with data");
        expect(!got, "a changed message was accepted");
        _, _, got = decrypt(*d, two, "with data");
        expect(got);
        // Cut short: the stream ends without the final message, which `finished` shows.
        expect(!d.finished);
    }
    // A different key, or a header from another stream.
    {
        other := key;
        other[0] ^= 1;
        d, ok := open_secretstream_decryptor(other, header);
        defer close(*d);
        _, _, got := decrypt(*d, one);
        expect(ok && !got);
        _, other_header := open_secretstream_encryptor(key);
        d2, ok2 := open_secretstream_decryptor(key, other_header);
        defer close(*d2);
        _, _, got = decrypt(*d2, one);
        expect(ok2 && !got);
    }
} @test

secretstream_rekeys_on_both_sides :: (t: *Test) {
    push_allocator(temp);
    key := test_key(Secretstream_Key, 1);
    e, header := open_secretstream_encryptor(key);
    defer close(*e);
    a, _ := encrypt(*e, "before");
    expect(rekey(*e));
    b, _ := encrypt(*e, "after");
    c, _ := encrypt(*e, "tagged", .REKEY);
    d, _ := encrypt(*e, "end", .FINAL);

    r, _ := open_secretstream_decryptor(key, header);
    defer close(*r);
    text, tag, ok := decrypt(*r, a);
    expect(ok && cast(string) text == "before");
    // Without the matching rekey, the next message doesn't open.
    copy := r;
    _, _, ok = decrypt(*copy, b);
    expect(!ok, "opened across a rekey the receiver didn't make");
    expect(rekey(*r));
    text, tag, ok = decrypt(*r, b);
    expect(ok && cast(string) text == "after");
    text, tag, ok = decrypt(*r, c);
    expect(ok && tag == .REKEY);
    text, tag, ok = decrypt(*r, d);
    expect(ok && cast(string) text == "end" && tag == .FINAL);
} @test

constant_time_equal_compares :: (t: *Test) {
    a: [64] u8;
    b: [64] u8;
    for *a it.* = cast(u8) ((it_index * 7) % 256);
    b = a;
    expect(constant_time_equal(a, b));
    for i: 0..a.count - 1 {
        b[i] ^= 0x01;
        expect(!constant_time_equal(a, b), tprint("equal with byte % different", i));
        b[i] ^= 0x01;
    }
    b[63] = 0;
    expect(!constant_time_equal(a, b));
    expect(constant_time_equal("", ""));
    expect(constant_time_equal("abc", u8.[0x61, 0x62, 0x63]));
    expect(!constant_time_equal("abc", "ab"));
    expect(!constant_time_equal("", "a"));
    expect(is_all_zero(""));
    zero: [16] u8;
    expect(is_all_zero(zero));
    zero[15] = 1;
    expect(!is_all_zero(zero));
} @test
