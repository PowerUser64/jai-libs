// Run from the binding's folder:
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "blake3";

main :: () {
    print("blake3 %\n", blake3_version());

    // One call.
    print("hash:      %\n", to_hex(hash("hello world")));

    // Streaming gives the same answer. A zero Hasher is ready to use.
    h: Hasher;
    update(*h, "hello ");
    update(*h, "world");
    print("streaming: %\n", to_hex(finalize(*h)));

    // Any output length.
    long: [64] u8;
    finalize(*h, long);
    view: [] u8 = long;
    print("64 bytes:  %\n", to_hex(view));

    // A message authentication code, checked in constant time.
    key: Blake3_Key;
    for *key it.* = cast(u8) it_index;
    tag := hash_keyed(key, "a message");
    print("mac ok:    %\n", equal(tag, hash_keyed(key, "a message")));
    print("forged:    %\n", equal(tag, hash_keyed(key, "another message")));

    // Key derivation.
    print("derived:   %\n", to_hex(derive_key("example.com 2026 session tokens v1", "secret material")));
}
