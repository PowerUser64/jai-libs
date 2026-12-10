// What works without a model: versions, errors, zero values.
#import "Basic";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "ggml";
#import "llama";

reports_its_version :: (t: *Test) {
    expect_equal(llama_version(), "1.0.0");
    expect_equal(ggml_version(), "1.0.0");
} @test

fails_clearly_without_a_model :: (t: *Test) {
    dir := copy_string(temp_dir(t));   // before any other temporary allocation, which would overwrite it
    defer free(dir);
    set_ggml_log_level(.NONE);
    model, error := open_llama_model("no/such/model.gguf");
    defer close(*model);
    expect_equal(error.kind, Llama_Error_Kind.NOT_FOUND);
    expect_equal(error_text(error), "NOT_FOUND: no file no/such/model.gguf");

    path := tprint("%/not-a-model.gguf", dir);
    require(write_entire_file(path, "GGUF, or so it says, but nothing after that is right at all."));
    _, bad := open_llama_model(path);
    expect_equal(bad.kind, Llama_Error_Kind.INVALID_MODEL, error_text(bad));
    expect(contains(bad.message, "not-a-model.gguf"));
    expect_equal(error_text(.{}), "no error");
} @test

zero_values_fail_or_do_nothing :: (t: *Test) {
    model: Llama_Model;
    close(*model);
    close(*model);
    tokens, error := tokenize(model, "hello");
    expect(tokens.count == 0 && error != "");
    expect_equal(detokenize(model, .[1, 2, 3]), "");
    expect_equal(token_piece(model, 1), "");
    expect_equal(metadata(model, "general.name"), "");
    expect_equal(beginning_of_text(model), -1);

    _, ctx_error := open_llama_context(*model);
    expect_equal(ctx_error.kind, Llama_Error_Kind.INVALID_INPUT);
    ctx: Llama_Context;
    close(*ctx);
    close(*ctx);
    clear(*ctx);
    sampler: Llama_Sampler;
    close(*sampler);
    _, gen_error := generate(*ctx, *sampler, "hi");
    expect_equal(gen_error.kind, Llama_Error_Kind.INVALID_INPUT);
    _, embed_error := embed(*ctx, "hi");
    expect_equal(embed_error.kind, Llama_Error_Kind.INVALID_INPUT);
    expect_equal(decode(*ctx, .[1]).kind, Llama_Error_Kind.INVALID_INPUT);
    expect_equal(sample(*sampler, *ctx), -1);

    made := make_sampler();
    expect(made.handle != null);
    close(*made);
    close(*made);
    g: Llama_Generation;
    free_generation(*g);
    free_generation(*g);
} @test
