// Temporary diagnostics: prints what one CPU variant of the binding computes for the golden prompt and embedding.
#import "Basic";
#import "Math";
#import "ggml";
#import "llama";
#load "../../bindings/llama/tests/golden.jai";

main :: () {
    args := get_command_line_arguments();
    variant := args[1];
    path := args[2];
    if variant != "best" assert(prefer_ggml_cpu_variant(variant));
    set_ggml_log_level(.ERROR);
    model, error := open_llama_model(path);
    assert(error.kind == .NONE, error_text(error));
    ctx:, error = open_llama_context(*model, .{context_size = 512});
    sampler := make_sampler(.{temperature = 0});
    result:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = 16});
    print("binding % (ran %): % tokens:", variant, ggml_cpu_variant(), result.tokens.count);
    for result.tokens print(" %", it);
    print("\n");
    ectx:, error = open_llama_context(*model, .{context_size = 512, threads = 4, embeddings = true, pooling = .MEAN});
    e:, error = embed(*ectx, EMBEDDING_TEXT);
    worst: float64 = 0;
    for e worst = max(worst, abs(cast(float64) it - EMBEDDING[it_index]));
    print("binding % embedding worst diff from x64 golden: %\n", variant, worst);
}
