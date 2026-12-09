// Temporary diagnostics: how fast one CPU variant of the binding generates, alone in the process.
#import "Basic";
#import "ggml";
#import "llama";
main :: () {
    args := get_command_line_arguments();
    variant := args[1];
    if variant != "best" && !prefer_ggml_cpu_variant(variant) { print("% can't run here\n", variant); return; }
    set_ggml_log_level(.ERROR);
    model, error := open_llama_model(args[2]);
    assert(error.kind == .NONE, error_text(error));
    ctx:, error = open_llama_context(*model, .{context_size = 512, threads = 4});
    sampler := make_sampler(.{temperature = 0});
    start := current_time_monotonic();
    result:, error = generate(*ctx, *sampler, "Once upon a time, there was a little girl named Lily.", .{max_tokens = 16});
    ms := to_milliseconds(current_time_monotonic() - start);
    print("binding % ran %: 16 tokens in % ms; first %, ", variant, ggml_cpu_variant(), ms, result.tokens[0]);
    for ggml_cpu_features() if it.value != "0" print("%=% ", it.name, it.value);
    print("\n");
}
