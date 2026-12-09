// Temporary diagnostics: the binding's embedding of each line of a file, under one CPU variant, one value a line.
#import "Basic";
#import "File";
#import "String";
#import "ggml";
#import "llama";
main :: () {
    args := get_command_line_arguments();
    if args[1] != "best" assert(prefer_ggml_cpu_variant(args[1]));
    set_ggml_log_level(.ERROR);
    model, error := open_llama_model(args[2]);
    assert(error.kind == .NONE, error_text(error));
    ctx:, error = open_llama_context(*model, .{context_size = 512, threads = 4, embeddings = true, pooling = .MEAN});
    text, ok := read_entire_file(args[3]);
    assert(ok);
    for line: split(text, "\n") {
        if !line continue;
        e:, error = embed(*ctx, line);
        assert(error.kind == .NONE, error_text(error));
        print("TEXT %\n", line);
        for e print("%\n", formatFloat(it, trailing_width = 9));
    }
}
