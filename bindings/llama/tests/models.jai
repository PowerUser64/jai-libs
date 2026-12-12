// Generation, tokenizing and embeddings with real models, compared with upstream (see golden.jai). Each test skips
// itself, saying so, if its model is missing. Get them with
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model
// Set LLAMA_MODELS to use a folder other than models/.
// Serial: each test here starts ggml's worker threads, which spin while they wait. Running several at once on a small machine
// oversubscribes it: on the 4-thread Windows runners this took tests from seconds to past the 120-second limit.
#import "Basic";
#import "String";
#import "Math";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "testkit";
#import "ggml";
#import "llama";

model_path :: (name: string) -> string {
    root := environment_variable("LLAMA_MODELS");
    if !root root = tprint("%../models", #filepath);
    return tprint("%/%", root, name);
}

STORIES :: "stories15M-q4_0.gguf";

open_model :: (t: *Test, name := STORIES, options := Llama_Model_Options.{}) -> Llama_Model #expand {
    path := model_path(name);
    if !file_exists(path) skip(t, tprint("no model at %; fetch it with tools/fetch_model.jai", path));
    set_ggml_log_level(.ERROR);
    model, error := open_llama_model(path, options);
    require(error.kind == .NONE, error_text(error));
    return model;
}

expect_tokens :: (got: [] Llama_Token, want: [] Llama_Token, loc := #caller_location) {
    expect(got.count == want.count, tprint("% tokens, expected %", got.count, want.count), loc = loc);
    for 0..min(got.count, want.count) - 1 {
        if got[it] != want[it] {
            expect(false, tprint("token % is %, expected % (and % more may differ)", it, got[it], want[it], got.count - it - 1), loc = loc);
            return;
        }
    }
}

describes_the_model :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    expect_equal(model.vocabulary_size, 32000);
    expect_equal(model.embedding_size, 288);
    expect_equal(model.training_context, 128);
    expect(contains(model.description, "Q4_0"), model.description);
    expect_equal(metadata(model, "general.architecture"), "llama");
    expect_equal(metadata(model, "no.such.key"), "");
    expect_equal(beginning_of_text(model), 1);
    expect_equal(end_of_text(model), 2);
    expect(is_end_of_generation(model, 2));
    expect(!is_end_of_generation(model, 2296));
} @test @serial

tokenizes_as_upstream :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    tokens := tokenize(model, PROMPT,, temp);
    expect_tokens(tokens, PROMPT_TOKENS);
    // Without the beginning-of-text token, and back to text.
    bare := tokenize(model, PROMPT, add_special = false,, temp);
    expect_tokens(bare, array_view(PROMPT_TOKENS, 1));
    expect_equal(detokenize(model, bare,, temp), PROMPT);
    // Without the beginning-of-text token, SentencePiece's space before the first word stays, as in llama.cpp.
    expect_equal(detokenize(model, tokens, remove_special = true,, temp), tprint(" %", PROMPT));
    expect_equal(detokenize(model, tokens, unparse_special = true,, temp), tprint("<s> %", PROMPT));
    // Pieces, one by one, as llama-simple prints them.
    builder: String_Builder;
    for tokens append(*builder, token_piece(model, it, special = true));
    expect_equal(builder_to_string(*builder,, temp), tprint("<s> %", PROMPT));
    expect_equal(token_piece(model, 1), "");
    // Round trips of text with no special meaning.
    for string.["Hello, world!", "  two spaces", "naïve café – ünïcödé ✓", "tabs\tand\nnewlines", "1234567890"] {
        round := detokenize(model, tokenize(model, it, add_special = false,, temp),, temp);
        expect_equal(round, it);
    }
} @test @serial

greedy_matches_llama_simple :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 512});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    result:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = GREEDY_TOKENS.count});
    defer free_generation(*result);
    require(error.kind == .NONE, error_text(error));
    expect_equal(result.prompt_tokens, PROMPT_TOKENS.count);
    expect_tokens(result.tokens, GREEDY_TOKENS);
    expect_equal(result.text, GREEDY_TEXT);
    expect_equal(result.stop, Llama_Stop.MAX_TOKENS);
    expect_equal(ctx.used, PROMPT_TOKENS.count + GREEDY_TOKENS.count - 1);
} @test @serial

// A seed replays and another differs, on a real model. What a seed gives here isn't compared with a list, since it depends on the
// compiler and instruction set; tests/sampler.jai explains why, and compares the samplers with upstream's exactly.
seeded_sampling_replays :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 512});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    COUNT :: 64;
    sampler := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, min_p = 0, seed = 42});
    defer close(*sampler);
    expect_equal(sampler_seed(sampler), 42);
    result:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = COUNT});
    defer free_generation(*result);
    require(error.kind == .NONE, error_text(error));
    expect_equal(result.tokens.count, COUNT);
    // The text is the tokens' pieces, one after another.
    pieces: String_Builder;
    for result.tokens append(*pieces, token_piece(model, it, special = true));
    expect_equal(result.text, builder_to_string(*pieces,, temp));

    // The same chain written out step by step gives the same, from a fresh start.
    clear(*ctx);
    steps := Llama_Sampler_Step.[.{kind = .TOP_K, count = 40}, .{kind = .TOP_P, value = 0.95}, .{kind = .TEMPERATURE, value = 0.8}, .{kind = .DISTRIBUTION, seed = 42}];
    by_hand := make_sampler(steps);
    defer close(*by_hand);
    again:, error = generate(*ctx, *by_hand, PROMPT, .{max_tokens = COUNT},, temp);
    require(error.kind == .NONE);
    expect_tokens(again.tokens, result.tokens);

    // Another seed goes elsewhere.
    clear(*ctx);
    other := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, min_p = 0, seed = 7});
    defer close(*other);
    different:, error = generate(*ctx, *other, PROMPT, .{max_tokens = COUNT},, temp);
    same := different.tokens.count == result.tokens.count;
    if same for different.tokens if it != result.tokens[it_index] same = false;
    expect(!same, "seed 7 gave what seed 42 gave");
} @test @serial

Stream :: struct {
    pieces: [..] string;
    tokens: [..] Llama_Token;
    stop_after: int;
}

streams_each_token :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 256, threads = 2});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    stream: Stream;
    stream.pieces.allocator = temp;
    stream.tokens.allocator = temp;
    stream.stop_after = 10;
    result:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = 64}, *stream, (s: *Stream, piece: string, token: Llama_Token) -> bool {
        array_add(*s.pieces, copy_string(piece,, temp));
        array_add(*s.tokens, token);
        return s.tokens.count < s.stop_after;
    });
    defer free_generation(*result);
    require(error.kind == .NONE, error_text(error));
    expect_equal(result.stop, Llama_Stop.STOPPED);
    expect_tokens(stream.tokens, array_view(GREEDY_TOKENS, 0, 10));
    expect_tokens(result.tokens, stream.tokens);
    builder: String_Builder;
    for stream.pieces append(*builder, it);
    expect_equal(builder_to_string(*builder,, temp), result.text);
    expect(begins_with(GREEDY_TEXT, result.text));

    // Generating again continues the same text: the context kept it, and the sampler is greedy.
    more:, error = generate(*ctx, *sampler, "", .{max_tokens = 4},, temp);
    expect_equal(error.kind, Llama_Error_Kind.INVALID_INPUT);   // an empty prompt has nothing to decode
    rest:, error = generate(*ctx, *sampler, token_piece(model, GREEDY_TOKENS[10]), .{max_tokens = 4},, temp);
    require(error.kind == .NONE, error_text(error));
    expect(rest.tokens.count == 4);
} @test @serial

fills_the_context :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 32, batch_size = 32});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    expect_equal(ctx.size, 256);    // llama.cpp rounds the KV cache up to 256
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    long := "Once upon a time there was a cat. ";
    builder: String_Builder;
    for 1..40 append(*builder, long);
    result:, error = generate(*ctx, *sampler, builder_to_string(*builder,, temp), .{max_tokens = 4},, temp);
    expect_equal(error.kind, Llama_Error_Kind.CONTEXT_FULL, error_text(error));
    clear(*ctx);
    expect_equal(ctx.used, 0);
    ok:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = 4},, temp);
    expect(error.kind == .NONE, error_text(error));
    expect_tokens(ok.tokens, array_view(GREEDY_TOKENS, 0, 4));
} @test @serial

stops_when_flagged :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 512});
    defer close(*ctx);
    require(error.kind == .NONE);
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    stop := true;
    set_abort(*ctx, *stop);
    _, aborted := generate(*ctx, *sampler, PROMPT, .{max_tokens = 8},, temp);
    expect_equal(aborted.kind, Llama_Error_Kind.ABORTED, error_text(aborted));
    set_abort(*ctx, null);
    clear(*ctx);
    result:, error = generate(*ctx, *sampler, PROMPT, .{max_tokens = 8},, temp);
    expect(error.kind == .NONE, error_text(error));
    expect_tokens(result.tokens, array_view(GREEDY_TOKENS, 0, 8));
} @test @serial

embeds_as_upstream :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 512, threads = 4, embeddings = true, pooling = .MEAN});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    e:, error = embed(*ctx, EMBEDDING_TEXT,, temp);
    require(error.kind == .NONE, error_text(error));
    require(e.count == EMBEDDING.count, tprint("% values", e.count));
    worst: float64 = 0;
    for e worst = max_or_nan(worst, abs(cast(float64) it - EMBEDDING[it_index]));
    // This input sits on a rounding tie (see golden.jai), so CPU variants and compilers land on either side of it. Upstream's
    // own builds differ from this value by up to 0.0023. The strict comparison is agrees_with_upstream_to_rounding, below.
    if !assert_that(worst, less_than(0.005)) print("largest difference from upstream %\n", worst);
    norm: float64;
    for e norm += cast(float64) it * it;
    if !assert_that(abs(norm - 1), less_than(1.0e-5)) print("|e|² = %\n", norm);

    // Like texts are closer than unlike ones.
    cat2:, error = embed(*ctx, "A cat was sitting on the mat.",, temp);
    other:, error = embed(*ctx, "The stock market fell sharply on Tuesday.",, temp);
    cosine :: (a: [] float32, b: [] float32) -> float64 { s: float64; for a s += cast(float64) it * b[it_index]; return s; }
    if !assert_that(cosine(e, cat2), greater_than(cosine(e, other))) print("cat·cat2 %, cat·other %\n", cosine(e, cat2), cosine(e, other));
    // And the same text gives the same embedding.
    again:, error = embed(*ctx, EMBEDDING_TEXT,, temp);
    for again expect(it == e[it_index], "a second embedding differs");

    // A generating context can't embed, and an embedding one can't generate.
    gen, gen_error := open_llama_context(*model, .{context_size = 256});
    defer close(*gen);
    _, no := embed(*gen, "x");
    expect_equal(no.kind, Llama_Error_Kind.INVALID_INPUT);
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    _, cannot := generate(*ctx, *sampler, "x");
    expect_equal(cannot.kind, Llama_Error_Kind.INVALID_INPUT);
} @test @serial

// Inputs on which every upstream build tried agrees to about 1e-7 (see golden.jai). 1e-4 allows for the adding order of
// other CPU variants, far below the values' own size (~0.05).
agrees_with_upstream_to_rounding :: (t: *Test) {
    model := open_model(t);
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 512, threads = 4, embeddings = true, pooling = .MEAN});
    defer close(*ctx);
    require(error.kind == .NONE, error_text(error));
    check :: (ctx: *Llama_Context, text: string, want: [] float64, loc := #caller_location) {
        e, error := embed(ctx, text,, temp);
        require(error.kind == .NONE, error_text(error));
        require(e.count == want.count, tprint("% values for %", e.count, text));
        worst: float64 = 0;
        for e worst = max_or_nan(worst, abs(cast(float64) it - want[it_index]));
        if !assert_that(worst, less_than(1.0e-4), loc = loc) print("largest difference from upstream on \"%\": %\n", text, worst);
    }
    check(*ctx, "Hello", EMBEDDING_HELLO);
    check(*ctx, "Be kind to others.", EMBEDDING_KIND);
    check(*ctx, "My dog likes to chase cats.", EMBEDDING_DOG);
} @test @serial

applies_chat_templates :: (t: *Test) {
    // Upstream's own cases from tests/test-chat-template.cpp at b12359: its conversation, two of its templates and the
    // text it expects from llama_chat_apply_template. No model needed.
    conversation := Llama_Chat_Message.[
        .{"system", "You are a helpful assistant"},
        .{"user", "Hello"},
        .{"assistant", "Hi there"},
        .{"user", "Who are you"},
        .{"assistant", "   I am an assistant   "},
        .{"user", "Another question"},
    ];
    CHATML_TEMPLATE :: "{% for message in messages %}{{'<|im_start|>' + message['role'] + '\\n' + message['content'] + '<|im_end|>' + '\\n'}}{% endfor %}{% if add_generation_prompt %}{{ '<|im_start|>assistant\\n' }}{% endif %}";
    CHATML_EXPECTED :: "<|im_start|>system\nYou are a helpful assistant<|im_end|>\n<|im_start|>user\nHello<|im_end|>\n<|im_start|>assistant\nHi there<|im_end|>\n<|im_start|>user\nWho are you<|im_end|>\n<|im_start|>assistant\n   I am an assistant   <|im_end|>\n<|im_start|>user\nAnother question<|im_end|>\n<|im_start|>assistant\n";
    GEMMA_TEMPLATE :: "{% if messages[0]['role'] == 'system' %}{{ raise_exception('System role not supported') }}{% endif %}{% for message in messages %}{% if (message['role'] == 'user') != (loop.index0 % 2 == 0) %}{{ raise_exception('Conversation roles must alternate user/assistant/user/assistant/...') }}{% endif %}{% if (message['role'] == 'assistant') %}{% set role = 'model' %}{% else %}{% set role = message['role'] %}{% endif %}{{ '<start_of_turn>' + role + '\\n' + message['content'] | trim + '<end_of_turn>\\n' }}{% endfor %}{% if add_generation_prompt %}{{'<start_of_turn>model\\n'}}{% endif %}";
    GEMMA_EXPECTED :: "<start_of_turn>user\nYou are a helpful assistant\n\nHello<end_of_turn>\n<start_of_turn>model\nHi there<end_of_turn>\n<start_of_turn>user\nWho are you<end_of_turn>\n<start_of_turn>model\nI am an assistant<end_of_turn>\n<start_of_turn>user\nAnother question<end_of_turn>\n<start_of_turn>model\n";

    text, error := apply_chat_template(CHATML_TEMPLATE, conversation,, temp);
    expect(error.kind == .NONE, error_text(error));
    expect_equal(text, CHATML_EXPECTED);
    text, error = apply_chat_template("chatml", conversation,, temp);
    expect_equal(text, CHATML_EXPECTED);
    text, error = apply_chat_template(GEMMA_TEMPLATE, conversation,, temp);
    expect_equal(text, GEMMA_EXPECTED);
    // Without the assistant's opening, the text ends with the last message.
    text, error = apply_chat_template("chatml", conversation, add_assistant = false,, temp);
    expect(ends_with(text, "Another question<|im_end|>\n"), text);

    _, unknown := apply_chat_template("INVALID TEMPLATE", conversation);
    expect_equal(unknown.kind, Llama_Error_Kind.INVALID_INPUT);
    _, none := apply_chat_template("", conversation);
    expect_equal(none.kind, Llama_Error_Kind.INVALID_INPUT);

    names := llama_chat_templates(,, temp);
    expect(array_find(names, "chatml") && array_find(names, "llama3") && array_find(names, "gemma"), tprint("%", names));
} @test @serial

chats_with_a_model :: (t: *Test) {
    // stories15M has no chat template of its own, so the conversation is formatted with a named one and its special
    // tokens are read as text; the point is the plumbing: template, prompt, generation.
    model := open_model(t);
    defer close(*model);
    expect_equal(model_chat_template(model), "");
    prompt, error := apply_chat_template("chatml", .[.{"user", "Tell me a story."}],, temp);
    require(error.kind == .NONE);
    ctx:, error = open_llama_context(*model, .{context_size = 256});
    defer close(*ctx);
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    result:, error = generate(*ctx, *sampler, prompt, .{max_tokens = 8},, temp);
    require(error.kind == .NONE, error_text(error));
    expect(result.tokens.count == 8);
    expect(result.prompt_tokens > 8);
} @test @serial

loads_only_the_vocabulary :: (t: *Test) {
    model := open_model(t, options = .{vocabulary_only = true});
    defer close(*model);
    expect_tokens(tokenize(model, PROMPT,, temp), PROMPT_TOKENS);
} @test @serial

reports_loading_progress :: (t: *Test) {
    path := model_path(STORIES);
    if !file_exists(path) skip(t, "no model; fetch it with tools/fetch_model.jai");
    set_ggml_log_level(.NONE);
    fractions: [..] float;
    fractions.allocator = temp;
    model, error := open_llama_model(path, .{}, *fractions, (f: *[..] float, x: float) -> bool { array_add(f, x); return true; });
    defer close(*model);
    require(error.kind == .NONE, error_text(error));
    expect(fractions.count >= 2);
    if fractions.count expect(fractions[fractions.count - 1] == 1, tprint("last %", fractions[fractions.count - 1]));

    // Returning false stops it.
    stopped, stop_error := open_llama_model(path, .{}, *fractions, (f: *[..] float, x: float) -> bool { return false; });
    defer close(*stopped);
    expect_equal(stop_error.kind, Llama_Error_Kind.ABORTED);
    expect(stopped.handle == null);
} @test @serial

the_tiny_model_runs_too :: (t: *Test) {
    model := open_model(t, "stories260K.gguf");
    defer close(*model);
    ctx, error := open_llama_context(*model, .{context_size = 256});
    defer close(*ctx);
    require(error.kind == .NONE);
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    result:, error = generate(*ctx, *sampler, TINY_PROMPT, .{max_tokens = TINY_TOKENS.count},, temp);
    require(error.kind == .NONE, error_text(error));
    expect_tokens(result.tokens, TINY_TOKENS);
    expect_equal(result.text, TINY_TEXT);
} @test @serial
