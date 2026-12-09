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
    print("\n  greedy:");
    for result.tokens print(" %", it);
    clear(*ctx);
    seeded := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, min_p = 0, seed = 42});
    sampled:, error = generate(*ctx, *seeded, "Once upon a time, there was a little girl named Lily.", .{max_tokens = 64});
    print("\n  seeded last 6:");
    for array_view(sampled.tokens, 58, 6) print(" %", it);
    print("\n");
}
