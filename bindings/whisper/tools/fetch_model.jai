// Downloads the model and recording the model tests and examples use, into models/. Nothing here is committed.
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model     (quick; hashing is slow when interpreted)
//   jaic tools/fetch_model.jai -interp                                          (works too)
// `dir=<path>` puts them somewhere other than models/; the tests then need WHISPER_MODELS=<path>.
//
//   ggml-tiny.en.bin  75 MB  OpenAI's Whisper tiny.en, converted by whisper.cpp's authors (MIT, like OpenAI's weights)
//   jfk.wav          344 kB  whisper.cpp's samples/jfk.wav: 11 s of John F. Kennedy's 1961 inaugural address, 16 kHz
//                            mono; a work of the US government, so public domain
// Each is pinned by commit and checked by SHA-256.
#load "../../../tools/build_common.jai";

Remote :: struct {
    url: string;
    sha256: string;
    path: string;
}

FILES :: Remote.[
    .{"https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-tiny.en.bin", "921e4cf8686fdd993dcd081a5da5b6c365bfde1162e72b08d75ac75289920b1f", "ggml-tiny.en.bin"},
    .{"https://raw.githubusercontent.com/ggml-org/whisper.cpp/v1.9.6/samples/jfk.wav", "59dfb9a4acb36fe2a2affc14bacbee2920ff435cb13cc314a08c13f66ba7860e", "jfk.wav"},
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
