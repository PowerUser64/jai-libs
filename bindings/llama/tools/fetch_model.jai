// Downloads the models the model tests and examples use, into models/. Nothing here is committed.
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model     (quick; hashing is slow when interpreted)
//   jaic tools/fetch_model.jai -interp                                          (works too)
// `dir=<path>` puts them somewhere other than models/; the tests then need LLAMA_MODELS=<path>.
//
//   stories15M-q4_0.gguf  18 MB  Andrej Karpathy's TinyStories llama2.c model, 15M parameters, quantized to Q4_0 by
//                                ggml's authors (MIT)
//   stories260K.gguf     1.1 MB  the same family at 260K parameters (MIT)
// Each is pinned by commit and checked by SHA-256.
#load "../../../tools/build_common.jai";

Remote :: struct {
    url: string;
    sha256: string;
    path: string;
}

FILES :: Remote.[
    .{"https://huggingface.co/ggml-org/models-moved/resolve/499bc8821c6b12b4e53c5bffcb21ec206f212d81/tinyllamas/stories15M-q4_0.gguf", "66967fbece6dbe97886593fdbb73589584927e29119ec31f08090732d1861739", "stories15M-q4_0.gguf"},
    .{"https://huggingface.co/ggml-org/models-moved/resolve/499bc8821c6b12b4e53c5bffcb21ec206f212d81/tinyllamas/stories260K.gguf", "270cba1bd5109f42d03350f60406024560464db173c0e387d91f0426d3bd256d", "stories260K.gguf"},
];

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dir := "models";
    for get_command_line_arguments() if begins_with(it, "dir=") dir = slice(it, 4, it.count - 4);
    for FILES fetch_file(it, dir);
    print("Models are in %\n", dir);
}

fetch_file :: (file: Remote, dir: string) {
    path := tprint("%/%", dir, file.path);
    if file_exists(path) {
        if matches(path, file.sha256) {
            print("have %\n", path);
            return;
        }
        print("% is damaged; fetching it again\n", path);
    }
    make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
    download(file.url, path);
    if !matches(path, file.sha256) {
        if !is_offline() file_delete(path);
        die("% does not have the expected SHA-256 (%)", file.url, file.sha256);
    }
}

matches :: (path: string, sha256: string) -> bool {
    bytes, ok := read_entire_file(path);
    if !ok return false;
    defer free(bytes);
    return sha256_hex(cast([] u8) bytes) == sha256;
}
