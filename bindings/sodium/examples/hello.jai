// Encrypts a message with a fresh key, decrypts it, and shows that a changed byte is caught. Then signs and verifies.
//   jaic examples/hello.jai -import_dir .. && ./examples/hello
#import "Basic";
#import "String";
#import "sodium";

main :: () {
    print("libsodium %\n", sodium_version());

    key := random_bytes(Secretbox_Key);
    nonce := random_bytes(Secretbox_Nonce);
    sealed := secretbox_encrypt("Hello from libsodium!", nonce, key);
    print("sealed:   % bytes, %\n", sealed.count, encode_hex(sealed));

    opened, ok := secretbox_decrypt(sealed, nonce, key);
    print("opened:   \"%\" (ok: %)\n", cast(string) opened, ok);

    sealed[sealed.count - 1] ^= 1;
    _, ok = secretbox_decrypt(sealed, nonce, key);
    print("tampered: ok: %\n", ok);

    pair := generate_key_pair(Ed25519_Key_Pair);
    defer secure_zero(*pair);
    signature := sign("Hello from libsodium!", pair.secret_key);
    print("signed:   %...\n", slice(encode_hex(signature), 0, 32));
    print("verified: %\n", verify(signature, "Hello from libsodium!", pair.public_key));

    print("BLAKE2b(\"abc\"): %\n", encode_hex(blake2b("abc")));
    secure_zero(key);
}
