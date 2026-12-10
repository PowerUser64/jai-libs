// Continues a prompt, printing each token as it comes.
//   jaic examples/generate.jai -import_dir .. -exe examples/generate.bin
//   examples/generate.bin models/stories15M-q4_0.gguf "Once upon a time" [seed]
// tools/fetch_model.jai gets the model. With a seed it samples (temperature 0.8, top-k 40, top-p 0.95); without, it's
// greedy, and gives what llama-simple gives.
#import "Basic";
#import "ggml";
#import "llama";

main :: () {
    args := get_command_line_arguments();
    if args.count < 3 { print("usage: % model.gguf prompt [seed]\n", args[0]); exit(2); }
    set_ggml_log_level(.WARN);
    model, error := open_llama_model(args[1]);
    defer close(*model);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    ctx:, error = open_llama_context(*model, .{context_size = 1024});
    defer close(*ctx);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    options := Llama_Sampler_Options.{temperature = 0};
    if args.count > 3 options = .{temperature = 0.8, top_k = 40, top_p = 0.95, min_p = 0, seed = cast(u32) string_to_int(args[3])};
    sampler := make_sampler(options);
    defer close(*sampler);

    print("%", args[2]);
    Nothing :: struct {}
    nothing: Nothing;
    result:, error = generate(*ctx, *sampler, args[2], .{max_tokens = 200}, *nothing, (n: *Nothing, piece: string, token: Llama_Token) -> bool {
        print("%", piece);
        return true;
    });
    defer free_generation(*result);
    print("\n\n(% prompt tokens, % new, stopped by %)\n", result.prompt_tokens, result.tokens.count, result.stop);
    if error.kind { print("%\n", error_text(error)); exit(1); }
}
