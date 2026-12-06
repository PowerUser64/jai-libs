// A short conversation: each turn is formatted with the model's chat template (or chatml, if it has none) and only the
// new part is decoded, since the context keeps the rest.
//   jaic examples/chat.jai -import_dir .. -exe examples/chat.bin
//   examples/chat.bin model.gguf
// Use an instruction-tuned model with a chat template for sensible answers; a story model like stories15M runs, but
// only continues text.
#import "Basic";
#import "String";
#import "ggml";
#import "llama";

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 { print("usage: % model.gguf\n", args[0]); exit(2); }
    set_ggml_log_level(.WARN);
    model, error := open_llama_model(args[1]);
    defer close(*model);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    ctx:, error = open_llama_context(*model, .{context_size = 2048});
    defer close(*ctx);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    sampler := make_sampler(.{temperature = 0.7, seed = 1});
    defer close(*sampler);

    template := model_chat_template(model);
    if !template template = "chatml";
    messages: [..] Llama_Chat_Message;
    array_add(*messages, .{"system", "You are a helpful assistant. Answer briefly."});
    shown := 0;   // how much of the formatted conversation the context has seen
    for question: string.["What is the capital of France?", "And of Italy?"] {
        array_add(*messages, .{"user", question});
        prompt, template_error := apply_chat_template(template, messages);
        if template_error.kind { print("%\n", error_text(template_error)); exit(1); }
        print("> %\n", question);
        reply, generate_error := generate(*ctx, *sampler, slice(prompt, shown, prompt.count - shown), .{max_tokens = 128});
        if generate_error.kind { print("%\n", error_text(generate_error)); exit(1); }
        print("%\n\n", trim(reply.text));
        array_add(*messages, .{"assistant", reply.text});
        // What the template makes of the conversation so far, with the reply, is what the context now holds.
        done, _ := apply_chat_template(template, messages, add_assistant = false);
        shown = done.count;
    }
}
