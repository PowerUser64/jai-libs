// llama.cpp: running large language models in GGUF files, on ggml. Load a model, tokenize and detokenize, generate text
// with a chain of samplers (temperature, top-k, top-p, min-p, repetition penalties, a seed), streaming each token to a
// procedure of yours as it comes, format conversations with chat templates, and compute embeddings.
//
// ```jai,no_run
// model, error := open_llama_model("models/stories15M-q4_0.gguf");
// defer close(*model);
// if error.kind { print("%\n", error_text(error)); exit(1); }
// ctx:, error = open_llama_context(*model, .{context_size = 512});
// defer close(*ctx);
// sampler := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, seed = 42});
// defer close(*sampler);
// result:, error = generate(*ctx, *sampler, "Once upon a time", .{max_tokens = 64});
// defer free_generation(*result);
// print("%\n", result.text);
// ```
//
// Memory: llama.cpp allocates models, contexts, their KV caches and samplers with `malloc`, C++ `new` and file mappings,
// not `context.allocator`; they're released by [close]. What this module returns (token lists, text, embeddings,
// generations) comes from `context.allocator`, so `,, temp` works.
//
// Logging: llama.cpp writes to stderr. `set_ggml_log_level(.WARN)` or `use_ggml_context_logger()`, from the ggml binding,
// which this one imports, sets it for llama.cpp too, process-wide.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "llama/c";`, which is the module this one
// uses, so `model.handle` and `ctx.handle` pass straight to it.

#import "Basic";
#import "ggml";

#load "raw.jai";

// llama.cpp's version, "1.0.0" (release b12359). Static.
llama_version :: () -> string {
    return "1.0.0";
} @UseResult

// The token ids of this model's vocabulary.
Llama_Token :: s32;

// What went wrong.
Llama_Error_Kind :: enum u8 {
    NONE;
    NOT_FOUND;        // no such model file
    INVALID_MODEL;    // not a GGUF model llama.cpp can load, or damaged
    INVALID_INPUT;    // bad arguments: no tokens, a context without embeddings, an unknown template...
    CONTEXT_FULL;     // the context has no room for more tokens; [clear] it or open a bigger one
    ABORTED;          // stopped by the caller
    FAILED;           // llama.cpp failed; `code` says how
}

Llama_Error :: struct {
    kind: Llama_Error_Kind;
    code: s32;        // llama.cpp's own number, when it gave one
    message: string;  // temporary
}

// One line, in temporary storage: "no error", or "NOT_FOUND: no file models/x.gguf".
error_text :: (error: Llama_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
}

#scope_module
fail :: (kind: Llama_Error_Kind, format: string, args: ..Any, code: s32 = 0) -> Llama_Error {
    return .{kind, code, tprint(format, ..args)};
}

started := false;

// llama.cpp's process-wide start, once, and its logger following the ggml binding's setting.
start :: () {
    if !started {
        C.llama_backend_init();
        started = true;
    }
    configured, callback, user_data := ggml_log_hook();
    if configured C.llama_log_set(xx callback, user_data);
}
#scope_export

// How to load a model.
Llama_Model_Options :: struct {
    gpu_layers := -1;          // layers to put on a GPU, -1 for all. This build is CPU only, so it changes nothing yet
    vocabulary_only := false;  // load the tokenizer alone, for tokenizing without the weights
    memory_map := true;        // map the file rather than read it
    check_tensors := false;    // validate the weights' data while loading
}

// A loaded model. Make one with [open_llama_model] and release it with [close], after every context made from it.
Llama_Model :: struct {
    handle: *C.llama_model;
    vocab: *C.llama_vocab;
    description: string;       // such as "llama ?B Q4_0"; from `context.allocator`, freed by [close]
    vocabulary_size: int;
    embedding_size: int;       // of what [embed] returns
    training_context: int;     // the context length it was trained with
    parameters: int;
    size_bytes: int;
    allocator: Allocator;
}

// Loads a GGUF model. Fails with `.NOT_FOUND` or `.INVALID_MODEL`.
open_llama_model :: (path: string, options := Llama_Model_Options.{}) -> Llama_Model, Llama_Error {
    Nothing :: struct {}
    nothing: Nothing;
    result, error := open_llama_model(path, options, *nothing);
    return result, error;
} @Opens

// Loads a GGUF model as above, calling `on_progress(user, fraction)` from 0 to 1 on this thread as it goes; return
// false from it to stop, and this fails with `.ABORTED`.
open_llama_model :: (path: string, options: Llama_Model_Options, user: *$T, on_progress: (user: *T, fraction: float) -> bool = null) -> Llama_Model, Llama_Error {
    start();
    FU :: #import "File_Utilities";
    if !FU.file_exists(path) return .{}, fail(.NOT_FOUND, "no file %", path);
    params: C.llama_model_params;
    C.llama_jai_model_default_params(*params);
    params.n_gpu_layers = cast(s32) options.gpu_layers;
    params.vocab_only = options.vocabulary_only;
    params.check_tensors = options.check_tensors;
    params.load_mode = ifx options.memory_map then .MMAP else .NONE;

    Thunk :: struct { caller: *#Context; user: *T; call: type_of(on_progress); stopped: bool; }
    thunk := Thunk.{*context, user, on_progress, false};
    progress :: (fraction: float32, data: *void) -> bool #c_call {
        t := cast(*Thunk) data;
        go_on := true;
        push_context t.caller.* { go_on = t.call(t.user, fraction); }
        if !go_on t.stopped = true;
        return go_on;
    }
    if on_progress {
        params.progress_callback = progress;
        params.progress_callback_user_data = *thunk;
    }
    handle := C.llama_jai_model_load_from_file(temp_c_string(path), *params);
    if thunk.stopped { if handle C.llama_model_free(handle); return .{}, fail(.ABORTED, "loading % was stopped by on_progress", path); }
    if !handle return .{}, fail(.INVALID_MODEL, "% isn't a GGUF model llama.cpp can load, or is damaged", path);

    m: Llama_Model;
    m.handle = handle;
    m.vocab = C.llama_model_get_vocab(handle);
    m.allocator = context.allocator;
    buffer: [256] u8;
    n := C.llama_model_desc(handle, buffer.data, buffer.count);
    m.description = copy_string(to_string(buffer.data, clamp(n, 0, buffer.count - 1)));
    m.vocabulary_size = C.llama_vocab_n_tokens(m.vocab);
    m.embedding_size = C.llama_model_n_embd_out(handle);
    m.training_context = C.llama_model_n_ctx_train(handle);
    m.parameters = cast(int) C.llama_model_n_params(handle);
    m.size_bytes = cast(int) C.llama_model_size(handle);
    return m, .{};
}

// Releases the model and zeroes it. Close its contexts first. Safe twice, and on a zero or failed value.
close :: (model: *Llama_Model) {
    if !model.handle return;
    C.llama_model_free(model.handle);
    push_allocator(model.allocator);
    free(model.description);
    model.* = .{};
}

// A metadata value of the model, such as "general.architecture", in temporary storage; "" if it has none.
metadata :: (model: Llama_Model, key: string) -> string {
    if !model.handle return "";
    c := temp_c_string(key);
    n := C.llama_model_meta_val_str(model.handle, c, null, 0);
    if n < 0 return "";
    buffer := talloc(n + 1);
    C.llama_model_meta_val_str(model.handle, c, buffer, cast(u64) n + 1);
    return to_string(buffer, n);
} @UseResult

// ---- Tokens -----------------------------------------------------------------------------------------------------

// Splits `text` into tokens. `add_special` adds the beginning-of-text token (and end, for some models) when the
// model asks for it; `parse_special` reads special tokens such as `<|im_start|>` written in the text as those tokens
// rather than as plain text. The list comes from `context.allocator`.
tokenize :: (model: Llama_Model, text: string, add_special := true, parse_special := false) -> [] Llama_Token, error: string {
    if !model.vocab return .[], "llama: the model isn't open";
    needed := -C.llama_tokenize(model.vocab, text.data, cast(s32) text.count, null, 0, add_special, parse_special);
    if needed <= 0 return .[], "";
    tokens := NewArray(needed, Llama_Token);
    got := C.llama_tokenize(model.vocab, text.data, cast(s32) text.count, tokens.data, cast(s32) needed, add_special, parse_special);
    if got != needed { array_free(tokens); return .[], tprint("llama: tokenizing gave % tokens, expected %", got, needed); }
    return tokens, "";
}

// Joins tokens back into text, from `context.allocator`. `remove_special` drops the beginning- and end-of-text
// tokens the model adds; `unparse_special` writes special tokens as their text rather than leaving them out.
detokenize :: (model: Llama_Model, tokens: [] Llama_Token, remove_special := false, unparse_special := false) -> string {
    if !model.vocab || !tokens.count return "";
    size := tokens.count * 8 + 16;
    while true {
        buffer := alloc(size);
        n := C.llama_detokenize(model.vocab, tokens.data, cast(s32) tokens.count, buffer, cast(s32) size, remove_special, unparse_special);
        if n >= 0 { result: string; result.data = buffer; result.count = n; return result; }
        free(buffer);
        size = -n;
    }
}

// The text one token stands for, in temporary storage. With `special`, special tokens such as `</s>` are written out;
// without, they're empty.
token_piece :: (model: Llama_Model, token: Llama_Token, special := false) -> string {
    if !model.vocab return "";
    buffer: [256] u8;
    n := C.llama_token_to_piece(model.vocab, token, buffer.data, buffer.count, 0, special);
    if n < 0 {
        big := talloc(-n);
        n = C.llama_token_to_piece(model.vocab, token, big, cast(s32) -n, 0, special);
        return to_string(big, max(n, 0));
    }
    return copy_string(to_string(buffer.data, n),, temp);
} @UseResult

// The model's beginning-of-text token, or -1 if it has none.
beginning_of_text :: (model: Llama_Model) -> Llama_Token {
    if !model.vocab return -1;
    return C.llama_vocab_bos(model.vocab);
} @UseResult

// The model's end-of-text token, or -1 if it has none.
end_of_text :: (model: Llama_Model) -> Llama_Token {
    if !model.vocab return -1;
    return C.llama_vocab_eos(model.vocab);
} @UseResult

// Whether `token` ends generation: end of text, end of turn, and the like.
is_end_of_generation :: (model: Llama_Model, token: Llama_Token) -> bool {
    if !model.vocab return false;
    return C.llama_vocab_is_eog(model.vocab, token);
} @UseResult

// ---- Contexts -----------------------------------------------------------------------------------------------------

// How embeddings are pooled over a text's tokens.
Llama_Pooling :: enum s32 {
    MODEL :: -1;   // what the model says; NONE for most text-generation models
    NONE  :: 0;    // one embedding per token, not pooled
    MEAN  :: 1;
    CLS   :: 2;
    LAST  :: 3;
}

// Whether to use flash attention.
Llama_Flash_Attention :: enum s32 {
    AUTO     :: -1;
    DISABLED :: 0;
    ENABLED  :: 1;
}

// How to set up a context: the KV cache and the threads.
Llama_Context_Options :: struct {
    context_size := 4096;      // tokens the KV cache holds: the prompt and everything generated. 0 for the model's own
    batch_size := 2048;        // most tokens per decode: a prompt longer than this is decoded in parts
    micro_batch_size := 512;   // tokens per compute step
    threads := 0;              // for generating; 0 for llama.cpp's default (4)
    batch_threads := 0;        // for prompts; 0 for the same as `threads`
    flash_attention := Llama_Flash_Attention.AUTO;
    kv_type := C.ggml_type.F16;   // the KV cache's element type; F16, Q8_0 and others trade quality for memory
    embeddings := false;       // for [embed]: compute embeddings rather than logits
    pooling := Llama_Pooling.MEAN;  // with `embeddings`
}

// A model's working state: its KV cache holds what has been decoded so far. Make one with [open_llama_context] and
// release it with [close]. One thread at a time per context; contexts of one model may run on several.
Llama_Context :: struct {
    handle: *C.llama_context;
    model: *Llama_Model;
    size: int;                 // tokens it can hold
    used: int;                 // tokens decoded into it so far
    embeddings: bool;
    abort: Abort_State;        // see [set_abort]
}

#scope_module
Abort_State :: struct {
    flag: *bool;
}
#scope_export

// Makes a context for `model`. `model` must stay open, and in place, while the context is open.
open_llama_context :: (model: *Llama_Model, options := Llama_Context_Options.{}) -> Llama_Context, Llama_Error {
    if !model || !model.handle return .{}, fail(.INVALID_INPUT, "the model isn't open");
    start();
    params: C.llama_context_params;
    C.llama_jai_context_default_params(*params);
    params.n_ctx = cast(u32) options.context_size;
    params.n_batch = cast(u32) options.batch_size;
    params.n_ubatch = cast(u32) min(options.micro_batch_size, options.batch_size);
    if options.threads > 0 params.n_threads = cast(s32) options.threads;
    if options.batch_threads > 0 params.n_threads_batch = cast(s32) options.batch_threads;
    else if options.threads > 0 params.n_threads_batch = cast(s32) options.threads;
    params.flash_attn_type = cast(C.llama_flash_attn_type) cast(s32) options.flash_attention;
    params.type_k = options.kv_type;
    params.type_v = options.kv_type;
    params.embeddings = options.embeddings;
    if options.embeddings params.pooling_type = cast(C.llama_pooling_type) cast(s32) options.pooling;
    params.no_perf = true;
    handle := C.llama_jai_init_from_model(model.handle, *params);
    if !handle return .{}, fail(.FAILED, "llama.cpp couldn't make a context of % tokens for this model", options.context_size);
    c: Llama_Context;
    c.handle = handle;
    c.model = model;
    c.size = cast(int) C.llama_n_ctx(handle);
    c.embeddings = options.embeddings;
    return c, .{};
} @Opens

// Releases the context and zeroes it. Safe twice, and on a zero or failed value.
close :: (ctx: *Llama_Context) {
    if ctx.handle C.llama_free(ctx.handle);
    ctx.* = .{};
}

// Forgets everything decoded, so the next [generate] starts afresh.
clear :: (ctx: *Llama_Context) {
    if !ctx.handle return;
    C.llama_memory_clear(C.llama_get_memory(ctx.handle), true);
    ctx.used = 0;
}

// Sets the threads for generating and for prompts.
set_threads :: (ctx: *Llama_Context, threads: int, batch_threads := 0) {
    if !ctx.handle return;
    C.llama_set_n_threads(ctx.handle, cast(s32) threads, cast(s32) ifx batch_threads > 0 then batch_threads else threads);
}

// Makes decoding in this context stop when `flag.*` becomes true, and [generate] and [embed] fail with `.ABORTED`.
// The flag is read from ggml's threads, so set it from anywhere. `flag` must outlive its use; pass null to stop
// watching.
set_abort :: (ctx: *Llama_Context, flag: *bool) {
    if !ctx.handle return;
    ctx.abort.flag = flag;
    check :: (data: *void) -> bool #c_call {
        flag := cast(*bool) data;
        return flag && flag.*;
    }
    if flag C.llama_set_abort_callback(ctx.handle, check, flag);
    else C.llama_set_abort_callback(ctx.handle, null, null);
}

// Decodes `tokens` after what the context holds, so the next token can be sampled. Most callers want [generate];
// this is for driving the loop yourself, with [sample].
decode :: (ctx: *Llama_Context, tokens: [] Llama_Token) -> Llama_Error {
    if !ctx.handle return fail(.INVALID_INPUT, "the context isn't open");
    if !tokens.count return fail(.INVALID_INPUT, "no tokens to decode");
    if ctx.used + tokens.count > ctx.size return fail(.CONTEXT_FULL, "% tokens after % don't fit in a context of %", tokens.count, ctx.used, ctx.size);
    code := C.llama_jai_decode(ctx.handle, tokens.data, cast(s32) tokens.count, cast(s32) ctx.used, 0, false);
    if code == 0 { ctx.used += tokens.count; return .{}; }
    // Some ubatches may have gone in before a failure; the memory says how far.
    last := C.llama_memory_seq_pos_max(C.llama_get_memory(ctx.handle), 0);
    ctx.used = cast(int) last + 1;
    if code == 1 return fail(.CONTEXT_FULL, "no room in the KV cache for % tokens", tokens.count, code = code);
    if code == 2 return fail(.ABORTED, "stopped by the abort flag", code = code);
    return fail(.FAILED, "llama_decode failed with code %", code, code = code);
}

// ---- Sampling -------------------------------------------------------------------------------------------------

// What [make_sampler] builds: the usual chain, in llama.cpp's usual order. With `temperature` 0 or below it is greedy:
// always the most likely token, and the other settings don't matter.
Llama_Sampler_Options :: struct {
    temperature := 0.8;
    top_k := 40;               // keep the k most likely; 0 for all
    top_p := 0.95;             // keep the most likely whose probabilities add up to p; 1 for all
    min_p := 0.05;             // drop tokens less likely than p times the most likely; 0 for none
    repeat_penalty := 1.0;     // above 1 discourages repeating the last `repeat_last` tokens
    repeat_last := 64;
    frequency_penalty := 0.0;
    presence_penalty := 0.0;
    seed: u32 = LLAMA_RANDOM_SEED;
}

// A seed that's different each time.
LLAMA_RANDOM_SEED :: 0xFFFF_FFFF;

// One step of a chain for [make_sampler]'s other form, which builds exactly the chain you list.
Llama_Sampler_Step :: struct {
    kind: enum u8 {
        GREEDY;        // pick the most likely; ends a chain
        DISTRIBUTION;  // pick at random by probability, from `seed`; ends a chain
        TOP_K;         // `count`
        TOP_P;         // `value`
        MIN_P;         // `value`
        TYPICAL;       // `value`
        TEMPERATURE;   // `value`
        PENALTIES;     // `count` last tokens, `value` repeat penalty, `frequency`, `presence`
    };
    value: float;
    count: int;
    seed: u32 = LLAMA_RANDOM_SEED;
    frequency: float;
    presence: float;
}

// A chain of samplers, which picks each next token. Make one with [make_sampler] and release it with [close]. It may
// remember what it picked (for penalties): [reset] forgets.
Llama_Sampler :: struct {
    handle: *C.llama_sampler;
}

// The usual chain from `options`: penalties, top-k, top-p, min-p, temperature, then a seeded random pick; or greedy.
make_sampler :: (options := Llama_Sampler_Options.{}) -> Llama_Sampler {
    steps: [..] Llama_Sampler_Step;
    steps.allocator = temp;
    if options.temperature <= 0 {
        array_add(*steps, .{kind = .GREEDY});
    } else {
        // Not !=, which is false with a NaN beside || on the official compiler: llama.cpp would never see it.
        if !(options.repeat_penalty == 1) || !(options.frequency_penalty == 0) || !(options.presence_penalty == 0)
            array_add(*steps, .{kind = .PENALTIES, count = options.repeat_last, value = xx options.repeat_penalty, frequency = xx options.frequency_penalty, presence = xx options.presence_penalty});
        if options.top_k > 0 array_add(*steps, .{kind = .TOP_K, count = options.top_k});
        if options.top_p < 1 array_add(*steps, .{kind = .TOP_P, value = xx options.top_p});
        if options.min_p > 0 array_add(*steps, .{kind = .MIN_P, value = xx options.min_p});
        array_add(*steps, .{kind = .TEMPERATURE, value = xx options.temperature});
        array_add(*steps, .{kind = .DISTRIBUTION, seed = options.seed});
    }
    return make_sampler(steps);
} @Opens

// Exactly the chain `steps` lists, in that order. It should end with `.GREEDY` or `.DISTRIBUTION`.
make_sampler :: (steps: [] Llama_Sampler_Step) -> Llama_Sampler {
    start();
    chain := C.llama_jai_sampler_chain_init(true);
    for steps {
        s: *C.llama_sampler;
        if it.kind == {
            case .GREEDY;       s = C.llama_sampler_init_greedy();
            case .DISTRIBUTION; s = C.llama_sampler_init_dist(it.seed);
            case .TOP_K;        s = C.llama_sampler_init_top_k(cast(s32) it.count);
            case .TOP_P;        s = C.llama_sampler_init_top_p(it.value, 1);
            case .MIN_P;        s = C.llama_sampler_init_min_p(it.value, 1);
            case .TYPICAL;      s = C.llama_sampler_init_typical(it.value, 1);
            case .TEMPERATURE;  s = C.llama_sampler_init_temp(it.value);
            case .PENALTIES;    s = C.llama_sampler_init_penalties(0, cast(s32) it.count, it.value, it.frequency, it.presence);
        }
        if s C.llama_sampler_chain_add(chain, s);
    }
    return .{chain};
} @Opens

// Releases the sampler and zeroes it. Safe twice, and on a zero value.
close :: (sampler: *Llama_Sampler) {
    if sampler.handle C.llama_sampler_free(sampler.handle);
    sampler.* = .{};
}

// Forgets the tokens the sampler has seen, and restarts its random sequence from its seed.
reset :: (sampler: *Llama_Sampler) {
    if sampler.handle C.llama_sampler_reset(sampler.handle);
}

// The seed the sampler's random pick uses: the one asked for, or the one chosen for `LLAMA_RANDOM_SEED`.
sampler_seed :: (sampler: Llama_Sampler) -> u32 {
    if !sampler.handle return 0;
    return C.llama_sampler_get_seed(sampler.handle);
} @UseResult

// Picks the next token from the last decode's logits, and lets the sampler remember it.
sample :: (sampler: *Llama_Sampler, ctx: *Llama_Context) -> Llama_Token {
    if !sampler.handle || !ctx.handle return -1;
    return C.llama_sampler_sample(sampler.handle, ctx.handle, -1);
}

// ---- Generating ---------------------------------------------------------------------------------------------

// How to generate.
Generate_Options :: struct {
    max_tokens := 256;          // at most this many new tokens
    add_special := true;        // add the beginning-of-text token, as for a fresh prompt; [generate] adds it only
                                // when the context is empty
    parse_special := true;      // read special tokens written in the prompt, such as those chat templates make
    special_pieces := false;    // give special tokens' text, such as `</s>`, in the output rather than nothing
}

// Why generation stopped.
Llama_Stop :: enum u8 {
    END_OF_GENERATION;   // the model ended it
    MAX_TOKENS;          // `max_tokens` were made
    STOPPED;             // the streaming procedure returned false
}

// What [generate] gives. Release it with [free_generation].
Llama_Generation :: struct {
    text: string;            // the new text, without the prompt
    tokens: [] Llama_Token;  // the new tokens; an end-of-generation token isn't among them
    prompt_tokens: int;      // how many the prompt took
    stop: Llama_Stop;
    allocator: Allocator;
}

// Frees a [Llama_Generation] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_generation :: (g: *Llama_Generation) {
    if !g.allocator.proc return;
    push_allocator(g.allocator);
    free(g.text);
    array_free(g.tokens);
    g.* = .{};
}

// Decodes `prompt` after what the context holds and generates from there with `sampler`, until the model ends it or
// `max_tokens` are made. The context keeps everything, so a second call continues the same text; [clear] it to start
// over. The result comes from `context.allocator`; release it with [free_generation].
generate :: (ctx: *Llama_Context, sampler: *Llama_Sampler, prompt: string, options := Generate_Options.{}) -> Llama_Generation, Llama_Error {
    Nothing :: struct {}
    nothing: Nothing;
    result, error := generate(ctx, sampler, prompt, options, *nothing, null);
    return result, error;
}

// Generates as above, calling `on_token(user, piece, token)` on this thread for each new token as it comes, with its
// text (temporary; empty for most special tokens); return false to stop. The result still holds everything.
generate :: (ctx: *Llama_Context, sampler: *Llama_Sampler, prompt: string, options: Generate_Options, user: *$T,
             on_token: (user: *T, piece: string, token: Llama_Token) -> bool) -> Llama_Generation, Llama_Error {
    if !ctx.handle || !ctx.model || !ctx.model.handle return .{}, fail(.INVALID_INPUT, "the context isn't open");
    if !sampler.handle return .{}, fail(.INVALID_INPUT, "the sampler isn't made");
    if ctx.embeddings return .{}, fail(.INVALID_INPUT, "this context computes embeddings; open one without for generating");
    model := ctx.model.*;
    prompt_tokens := tokenize(model, prompt, add_special = options.add_special && ctx.used == 0, parse_special = options.parse_special,, temp);
    if !prompt_tokens.count return .{}, fail(.INVALID_INPUT, "the prompt has no tokens");

    error := decode(ctx, prompt_tokens);
    if error.kind return .{}, error;

    result: Llama_Generation;
    result.allocator = context.allocator;
    result.prompt_tokens = prompt_tokens.count;
    tokens: [..] Llama_Token;
    text: String_Builder;
    result.stop = .MAX_TOKENS;
    while tokens.count < options.max_tokens {
        token := sample(sampler, ctx);
        if is_end_of_generation(model, token) { result.stop = .END_OF_GENERATION; break; }
        array_add(*tokens, token);
        piece := token_piece(model, token, options.special_pieces);
        append(*text, piece);
        if on_token && !on_token(user, piece, token) { result.stop = .STOPPED; break; }
        if tokens.count == options.max_tokens break;
        single := token;
        error = decode(ctx, .[single]);
        if error.kind break;
    }
    result.tokens = tokens;
    result.text = builder_to_string(*text);
    return result, error;
}

// ---- Chat templates -------------------------------------------------------------------------------------------

// One message of a conversation: `role` is "system", "user" or "assistant".
Llama_Chat_Message :: struct {
    role: string;
    content: string;
}

// Formats a conversation as the model expects its prompt, ending with the start of the assistant's reply when
// `add_assistant`. `template` is the name of one of llama.cpp's built-in templates ([llama_chat_templates]), such as
// "chatml" or "llama3", a Jinja template text that llama.cpp recognizes as one of them, or "" for the model's own.
// Fails with `.INVALID_INPUT` for a template llama.cpp doesn't know. The text comes from `context.allocator`.
//
// llama.cpp doesn't run Jinja here: it matches the template against the ones it knows.
apply_chat_template :: (template: string, messages: [] Llama_Chat_Message, add_assistant := true, model: *Llama_Model = null) -> string, Llama_Error {
    tmpl := template;
    if !tmpl {
        if model tmpl = model_chat_template(model.*);
        if !tmpl return "", fail(.INVALID_INPUT, "no template given, and the model has none");
    }
    c_messages := NewArray(messages.count, C.llama_chat_message,, temp);
    total := 0;
    for messages {
        c_messages[it_index].role = temp_c_string(it.role);
        c_messages[it_index].content = temp_c_string(it.content);
        total += it.role.count + it.content.count;
    }
    c_template := temp_c_string(tmpl);
    size := 2 * total + 256;
    while true {
        buffer := alloc(size);
        n := C.llama_chat_apply_template(c_template, c_messages.data, cast(u64) c_messages.count, add_assistant, buffer, cast(s32) size);
        if n < 0 { free(buffer); return "", fail(.INVALID_INPUT, "llama.cpp doesn't know this chat template: %", ifx tmpl.count > 60 then tprint("%...", slice(tmpl, 0, 60)) else tmpl); }
        if n <= size { result: string; result.data = buffer; result.count = n; return result, .{}; }
        free(buffer);
        size = n;
    }
    return "", .{};
}

#scope_module
String :: #import "String";
slice :: String.slice;
#scope_export

// The model's own chat template, from its metadata, borrowed until [close]; "" if it has none.
model_chat_template :: (model: Llama_Model, name := "") -> string {
    if !model.handle return "";
    t := C.llama_model_chat_template(model.handle, ifx name then temp_c_string(name) else null);
    return to_string(t);
} @UseResult

// The names of llama.cpp's built-in chat templates. The list comes from `context.allocator`; the names are static.
llama_chat_templates :: () -> [] string {
    n := C.llama_chat_builtin_templates(null, 0);
    if n <= 0 return .[];
    names := NewArray(n, *u8,, temp);
    C.llama_chat_builtin_templates(names.data, cast(u64) n);
    result := NewArray(n, string);
    for names result[it_index] = to_string(it);
    return result;
}

// ---- Embeddings -----------------------------------------------------------------------------------------------

// The embedding of `text`, pooled as the context was opened with, and scaled to unit length when `normalize`. The
// context must be opened with `embeddings = true` and a pooling other than `.NONE`; it's cleared first. The values
// come from `context.allocator`.
embed :: (ctx: *Llama_Context, text: string, normalize := true) -> [] float32, Llama_Error {
    if !ctx.handle || !ctx.model return .[], fail(.INVALID_INPUT, "the context isn't open");
    if !ctx.embeddings return .[], fail(.INVALID_INPUT, "this context wasn't opened with embeddings = true");
    tokens := tokenize(ctx.model.*, text, add_special = true, parse_special = false,, temp);
    if !tokens.count return .[], fail(.INVALID_INPUT, "the text has no tokens");
    if tokens.count > ctx.size return .[], fail(.CONTEXT_FULL, "% tokens don't fit in a context of %", tokens.count, ctx.size);
    clear(ctx);
    code := C.llama_jai_decode(ctx.handle, tokens.data, cast(s32) tokens.count, 0, 0, true);
    clear(ctx);
    if code == 2 return .[], fail(.ABORTED, "stopped by the abort flag", code = code);
    if code != 0 return .[], fail(.FAILED, "llama_decode failed with code %", code, code = code);
    values := C.llama_get_embeddings_seq(ctx.handle, 0);
    if !values return .[], fail(.INVALID_INPUT, "no pooled embedding: open the context with a pooling other than .NONE");
    n := ctx.model.embedding_size;
    result := NewArray(n, float32);
    memcpy(result.data, values, n * size_of(float32));
    if normalize {
        Math :: #import "Math";
        sum: float64;
        for result sum += cast(float64) it * it;
        norm := Math.sqrt(sum);
        if norm > 0 for *result it.* = cast(float32) (it.* / norm);
    }
    return result, .{};
}
