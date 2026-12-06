// Public-key cryptography between two parties: signing, a box from Alice to Bob, an anonymous sealed box, and a key
// exchange that gives both sides the same session keys for an AEAD.
//   jaic examples/public_key.jai -import_dir .. && ./examples/public_key
#import "Basic";
#import "sodium";

main :: () {
    // Signatures: anyone with Alice's public key can check that a message is hers, and unchanged.
    alice_signing := generate_key_pair(Ed25519_Key_Pair);
    defer secure_zero(*alice_signing);
    announcement := "Alice's new box key follows";
    signature := sign(announcement, alice_signing.secret_key);
    print("signature verifies: %; on a changed message: %\n",
        verify(signature, announcement, alice_signing.public_key),
        verify(signature, "Alice's new box key follows!", alice_signing.public_key));

    // A box: Bob can read it, and knows Alice sent it.
    alice := generate_key_pair(Box_Key_Pair);
    bob := generate_key_pair(Box_Key_Pair);
    defer {
        secure_zero(*alice);
        secure_zero(*bob);
    }
    nonce := random_bytes(Box_Nonce);
    boxed, boxed_ok := box_encrypt("lunch at noon?", nonce, bob.public_key, alice.secret_key);
    opened, opened_ok := box_decrypt(boxed, nonce, alice.public_key, bob.secret_key);
    print("box: % bytes, Bob reads \"%\" (%)\n", boxed.count, cast(string) opened, boxed_ok && opened_ok);

    // A sealed box: only Bob can read it, and nobody can tell who sent it.
    sealed, sealed_ok := sealed_box_encrypt("anonymous feedback", bob.public_key);
    unsealed, unsealed_ok := sealed_box_decrypt(sealed, bob);
    print("sealed box: % bytes, Bob reads \"%\" (%)\n", sealed.count, cast(string) unsealed, sealed_ok && unsealed_ok);

    // Key exchange: each side computes the same pair of session keys from its own key pair and the other's public key.
    client := generate_key_pair(Kx_Key_Pair);
    server := generate_key_pair(Kx_Key_Pair);
    defer {
        secure_zero(*client);
        secure_zero(*server);
    }
    c, c_ok := kx_client_session_keys(client, server.public_key);
    s, s_ok := kx_server_session_keys(server, client.public_key);
    defer {
        secure_zero(*c);
        secure_zero(*s);
    }
    assert(c_ok && s_ok);
    request_nonce := random_bytes(Xchacha20poly1305_Nonce);
    request := xchacha20poly1305_encrypt("GET /balance", request_nonce, c.transmit);
    received, received_ok := xchacha20poly1305_decrypt(request, request_nonce, s.receive);
    print("session: the server reads \"%\" (%)\n", cast(string) received, received_ok);
    if !(boxed_ok && opened_ok && sealed_ok && unsealed_ok && received_ok) exit(1);
}
