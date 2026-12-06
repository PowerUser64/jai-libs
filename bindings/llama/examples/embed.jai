// Embeds a few sentences and prints how alike each pair is (cosine similarity, from -1 to 1).
//   jaic examples/embed.jai -import_dir .. -exe examples/embed.bin
//   examples/embed.bin models/stories15M-q4_0.gguf
// A model made for embeddings gives better ones; any model works.
#import "Basic";
#import "ggml";
#import "llama";

SENTENCES :: string.["The cat sat on the mat.", "A cat was sitting on the mat.", "The stock market fell sharply on Tuesday."];

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 { print("usage: % model.gguf\n", args[0]); exit(2); }
    set_ggml_log_level(.WARN);
    model, error := open_llama_model(args[1]);
    defer close(*model);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    ctx:, error = open_llama_context(*model, .{context_size = 512, embeddings = true, pooling = .MEAN});
    defer close(*ctx);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    embeddings: [SENTENCES.count] [] float32;
    for SENTENCES {
        embeddings[it_index], error = embed(*ctx, it);
        if error.kind { print("%\n", error_text(error)); exit(1); }
    }
    print("% values each\n", embeddings[0].count);
    for i: 0..SENTENCES.count - 1 for j: i + 1..SENTENCES.count - 1 {
        dot: float64;
        for embeddings[i] dot += cast(float64) it * embeddings[j][it_index];
        print("%  \"%\" · \"%\"\n", formatFloat(dot, trailing_width = 3), SENTENCES[i], SENTENCES[j]);
    }
}
