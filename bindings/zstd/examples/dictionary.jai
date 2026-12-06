// Trains a dictionary on small JSON records and shows how much it helps compress new ones, which on their own are too
// small to compress well.
#import "Basic";
#import "zstd";

record :: (i: int) -> string {
    NAMES :: string.["alice", "bob", "carol", "dave", "erin", "frank"];
    return tprint("{\"id\":%,\"name\":\"%\",\"email\":\"%@example.com\",\"plan\":\"%\",\"verified\":%}",
                  i, NAMES[i % NAMES.count], NAMES[i * 5 % NAMES.count], ifx i % 3 then "free" else "pro", i % 2 == 0);
}

main :: () {
    samples: [..] string;
    for 0..999 array_add(*samples, record(it));
    dictionary, error := train_dictionary(samples, max_size = 4096);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    defer array_free(dictionary);
    print("trained a % byte dictionary, ID %, on % records\n", dictionary.count, dictionary_id(dictionary), samples.count);

    with := open_compressor(.{ level = 19, dictionary = dictionary });
    defer close(*with);
    d := open_decompressor(dictionary);
    defer close(*d);

    raw, alone, together := 0, 0, 0;
    for 5000..5099 {
        text := record(it);
        a := compress(text, 19,, temp);
        b := compress(*with, text,, temp);
        back, back_error := decompress(*d, b,, temp);
        if back_error.kind || cast(string) back != text {
            print("record % didn't come back: %\n", it, error_text(back_error));
            exit(1);
        }
        raw += text.count;
        alone += a.count;
        together += b.count;
    }
    print("100 new records: % bytes, % compressed alone, % with the dictionary\n", raw, alone, together);
    if together * 2 > alone exit(1);
}
