// Formats a conversation with a chat template, without a model. For generating, see generate.jai and chat.jai.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "ggml";
#import "llama";

main :: () {
    print("llama.cpp %, on ggml % with the % CPU variant\n", llama_version(), ggml_version(), ggml_cpu_variant());
    print("built-in chat templates:");
    for llama_chat_templates() print(" %", it);
    print("\n\n");
    conversation := Llama_Chat_Message.[
        .{"system", "You are a helpful assistant."},
        .{"user", "What is ggml?"},
    ];
    text, error := apply_chat_template("chatml", conversation);
    assert(error.kind == .NONE, error_text(error));
    print("%", text);
    assert(text == "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\nWhat is ggml?<|im_end|>\n<|im_start|>assistant\n");
}
