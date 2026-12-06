// Encrypts a file with a password, then decrypts it again: Argon2id turns the password into a key, and secretstream
// encrypts the file in chunks, so files of any size need only a chunk of memory. Writes examples/notes.txt and
// examples/notes.txt.enc, beside this file.
//   jaic examples/encrypt_file.jai -import_dir .. && ./examples/encrypt_file
//
// The encrypted file is: a magic string, the salt, the stream header, then each chunk with its 17 bytes of overhead.
#import "Basic";
#import "File";
#import "String";
#import "sodium";

MAGIC :: "jai-sodium-example-v1";
CHUNK :: 4096;
// Cheap limits keep the example quick. Use .MODERATE or .SENSITIVE for real files.
LIMITS :: Password_Limits.{ passes = 2, memory = 32 * 1024 * 1024 };

main :: () {
    folder := path_strip_filename(#file);
    plain_path := tprint("%notes.txt", folder);
    sealed_path := tprint("%notes.txt.enc", folder);

    // Something to encrypt: a few chunks' worth of text.
    builder: String_Builder;
    for 1..500 print_to_builder(*builder, "line %: the quick brown fox jumps over the lazy dog\n", it);
    original := builder_to_string(*builder);
    write_entire_file(plain_path, original);

    if !encrypt_file(plain_path, sealed_path, "correct horse battery staple") {
        print("encryption failed\n");
        exit(1);
    }
    sealed, _ := read_entire_file(sealed_path);
    print("encrypted % bytes into % bytes: %\n", original.count, sealed.count, sealed_path);

    decrypted, ok := decrypt_file(sealed_path, "correct horse battery staple");
    print("decrypted with the right password: %, and it matches: %\n", ok, ok && decrypted == original);
    _, ok = decrypt_file(sealed_path, "wrong password");
    print("decrypted with a wrong password: %\n", ok);
    if decrypted != original exit(1);
}

encrypt_file :: (from: string, to: string, password: string) -> bool {
    text, read_ok := read_entire_file(from);
    if !read_ok return false;
    salt := random_bytes(Password_Salt);
    key_bytes, ok := derive_key_from_password(password, salt, 32, LIMITS);
    if !ok return false;
    defer {
        secure_zero(key_bytes);
        array_free(key_bytes);
    }
    key: Secretstream_Key;
    memcpy(key.data, key_bytes.data, key.count);
    defer secure_zero(key);

    encryptor, header := open_secretstream_encryptor(key);
    defer close(*encryptor);
    out: String_Builder;
    append(*out, MAGIC);
    append(*out, cast(string) array_view(salt, 0, salt.count));
    append(*out, cast(string) array_view(header, 0, header.count));
    rest := text;
    while true {
        piece := slice(rest, 0, min(CHUNK, rest.count));
        rest = advance(rest, piece.count);
        last := rest.count == 0;
        sealed, sealed_ok := encrypt(*encryptor, piece, ifx last then Secretstream_Tag.FINAL else .MESSAGE);
        if !sealed_ok return false;
        append(*out, cast(string) sealed);
        array_free(sealed);
        if last break;
    }
    return write_entire_file(to, builder_to_string(*out));
}

// The file's text, from `context.allocator`, or false if the password is wrong or the file was changed or cut short.
decrypt_file :: (path: string, password: string) -> string, bool {
    data, read_ok := read_entire_file(path);
    if !read_ok || !begins_with(data, MAGIC) return "", false;
    data = advance(data, MAGIC.count);
    salt: Password_Salt;
    header: Secretstream_Header;
    if data.count < salt.count + header.count return "", false;
    memcpy(salt.data, data.data, salt.count);
    memcpy(header.data, data.data + salt.count, header.count);
    data = advance(data, salt.count + header.count);

    key_bytes, ok := derive_key_from_password(password, salt, 32, LIMITS);
    if !ok return "", false;
    defer {
        secure_zero(key_bytes);
        array_free(key_bytes);
    }
    key: Secretstream_Key;
    memcpy(key.data, key_bytes.data, key.count);
    defer secure_zero(key);

    decryptor, opened := open_secretstream_decryptor(key, header);
    defer close(*decryptor);
    if !opened return "", false;
    out: String_Builder;
    while data.count {
        piece := slice(data, 0, min(CHUNK + SECRETSTREAM_OVERHEAD_BYTES, data.count));
        data = advance(data, piece.count);
        text, tag, chunk_ok := decrypt(*decryptor, piece);
        if !chunk_ok return "", false;
        append(*out, cast(string) text);
        array_free(text);
        if tag == .FINAL && data.count return "", false; // data after the end
    }
    // Without the final chunk, the file was cut short.
    if !decryptor.finished return "", false;
    return builder_to_string(*out), true;
}
