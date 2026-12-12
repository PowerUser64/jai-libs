// whisper.cpp: speech recognition with OpenAI's Whisper models, on ggml. Open a model file, hand it 16 kHz mono audio as
// float32 samples, and get the text back in timed segments, with tokens, their probabilities and optional token times.
// It can also translate to English, detect the language, and report progress and stop early.
//
// ```jai,no_run
// samples := NewArray(16000 * 5, float32);   // your audio: 16 kHz mono, in [-1, 1]
// whisper, error := open_whisper("models/ggml-tiny.en.bin");
// defer close(*whisper);
// if error.kind { print("%\n", error_text(error)); exit(1); }
// transcript:, error = transcribe(*whisper, samples);
// defer free_transcript(*transcript);
// for transcript.segments print("[% --> %] %\n", it.start_ms, it.end_ms, it.text);
// ```
//
// Memory: whisper.cpp allocates models, states and its results with `malloc` and C++ `new`, not `context.allocator`, and
// this module frees what it uses before returning; a [Transcript], token lists and anything else returned are copies
// from `context.allocator`, so `,, temp` works.
//
// Logging: whisper.cpp writes to stderr. `set_ggml_log_level(.WARN)` or `use_ggml_context_logger()`, from the ggml
// binding, which this one imports, sets it for whisper.cpp too, process-wide.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "whisper/c";`, which is the module this one
// uses, so `whisper.handle` passes straight to it.

#import "Basic";
#import "ggml";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// whisper.cpp's version, "1.9.6". Static.
whisper_version :: () -> string {
    return to_string(C.whisper_version());
} @UseResult

// What went wrong.
Whisper_Error_Kind :: enum u8 {
    NONE;
    NOT_FOUND;      // no such model file
    INVALID_MODEL;  // not a whisper.cpp model, or damaged
    INVALID_INPUT;  // bad audio or options, such as an unknown language
    ABORTED;        // stopped by the caller's `should_abort`
    FAILED;         // whisper.cpp failed while running; `code` says where
}

Whisper_Error :: struct {
    kind: Whisper_Error_Kind;
    code: s32;        // whisper.cpp's own number, when it gave one
    message: string;  // temporary
}

// One line, in temporary storage: "no error", or "INVALID_MODEL: models/x.bin isn't a whisper.cpp model".
error_text :: (error: Whisper_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
}

#scope_module
fail :: (kind: Whisper_Error_Kind, format: string, args: ..Any, code: s32 = 0) -> Whisper_Error {
    return .{kind, code, tprint(format, ..args)};
}
#scope_export

// How to open a model.
Whisper_Model_Options :: struct {
    // Use a GPU when this build has one. This build is CPU only, so it changes nothing yet.
    use_gpu := true;
    flash_attention := true;   // whisper.cpp's default; the CPU backend has it too
}

// A loaded model. Make one with [open_whisper] and release it with [close]. Transcribing allocates a fresh state per
// call, so one model may be used from several threads at once.
Whisper :: struct {
    handle: *C.whisper_context;
    multilingual: bool;
    model_type: string;      // static while open: "tiny", "base", "small", "medium" or "large"
    vocabulary_size: int;
}

// Loads a whisper.cpp model (a `ggml-*.bin` file). Fails with `.NOT_FOUND` or `.INVALID_MODEL`.
open_whisper :: (path: string, options := Whisper_Model_Options.{}) -> Whisper, Whisper_Error {
    sync_logging();
    if !file_exists_here(path) return .{}, fail(.NOT_FOUND, "no file %", path);
    params := context_params(options);
    defer C.whisper_free_context_params(params);
    handle := C.whisper_jai_init_from_file_no_state(temp_c_string(path), params);
    if !handle return .{}, fail(.INVALID_MODEL, "% isn't a whisper.cpp model, or is damaged", path);
    return wrap(handle), .{};
} @Opens

// Loads a model from memory. `bytes` may be freed once this returns. Fails with `.INVALID_MODEL`.
open_whisper :: (bytes: [] u8, options := Whisper_Model_Options.{}) -> Whisper, Whisper_Error {
    sync_logging();
    if !bytes.count return .{}, fail(.INVALID_MODEL, "no bytes given");
    params := context_params(options);
    defer C.whisper_free_context_params(params);
    handle := C.whisper_jai_init_from_buffer_no_state(bytes.data, cast(u64) bytes.count, params);
    if !handle return .{}, fail(.INVALID_MODEL, "these % bytes aren't a whisper.cpp model, or are damaged", bytes.count);
    return wrap(handle), .{};
} @Opens

// Releases the model and zeroes `whisper`. Safe twice, and on a zero or failed value.
close :: (whisper: *Whisper) {
    if whisper.handle C.whisper_free(whisper.handle);
    whisper.* = .{};
}

#scope_module
context_params :: (options: Whisper_Model_Options) -> *C.whisper_context_params {
    params := C.whisper_context_default_params_by_ref();
    params.use_gpu = options.use_gpu;
    params.flash_attn = options.flash_attention;
    return params;
}

wrap :: (handle: *C.whisper_context) -> Whisper {
    w: Whisper;
    w.handle = handle;
    w.multilingual = C.whisper_is_multilingual(handle) != 0;
    w.model_type = to_string(C.whisper_model_type_readable(handle));
    w.vocabulary_size = C.whisper_n_vocab(handle);
    return w;
}

file_exists_here :: (path: string) -> bool {
    FU :: #import "File_Utilities";
    return FU.file_exists(path);
}

// Lets whisper.cpp's own logger follow the ggml binding's setting, once it has one.
sync_logging :: () {
    configured, callback, user_data := ggml_log_hook();
    if configured C.whisper_log_set(xx callback, user_data);
}
#scope_export

// How a transcript is searched for: the most likely token at each step, or several candidates kept at once.
Whisper_Strategy :: enum u8 {
    GREEDY;
    BEAM_SEARCH;
}

// How to transcribe. The defaults are whisper.cpp's own (`whisper_full_default_params`), except that nothing is printed.
Transcribe_Options :: struct {
    strategy := Whisper_Strategy.GREEDY;
    beam_size := 5;            // for `.BEAM_SEARCH`
    best_of := 5;              // candidates when sampling at a temperature above 0, for `.GREEDY`
    threads := 0;              // 0: whisper.cpp's default, up to 4

    language := "en";          // a code such as "de", or "auto" to detect it; English-only models take "en" only
    translate := false;        // into English, with a multilingual model

    timestamps := true;        // false: one untimed run of text per 30 s window
    token_timestamps := false; // a start and end time for each token too
    single_segment := false;   // one segment per window, for streaming
    max_segment_length := 0;   // in characters; 0 for no limit. Needs `token_timestamps`
    split_on_word := false;    // with `max_segment_length`, split between words rather than tokens
    max_segment_tokens := 0;   // 0 for no limit

    offset_ms := 0;            // where to start in the audio
    duration_ms := 0;          // how much to transcribe; 0 for all of it
    initial_prompt := "";      // text to condition the first window on, such as names and spelling
    no_context := true;        // don't condition each window on the text of the one before

    temperature := 0.0;
    temperature_increment := 0.2;   // raise the temperature by this when a window fails the thresholds; 0 for never
    entropy_threshold := 2.4;
    logprob_threshold := -1.0;
    no_speech_threshold := 0.6;
    suppress_blank := true;
    suppress_non_speech := false;   // suppress tokens such as "[Music]"
}

// What [transcribe] gives. Release it with [free_transcript].
Transcript :: struct {
    segments: [] Whisper_Segment;
    language: string;          // static: the code of the language transcribed, such as "en"
    allocator: Allocator;
}

// A stretch of text with its times. Times are in milliseconds from the start of the audio, at whisper.cpp's 10 ms
// resolution.
Whisper_Segment :: struct {
    start_ms: int;
    end_ms: int;
    text: string;
    tokens: [] Whisper_Token;
    no_speech_probability: float32;
    speaker_turn_next: bool;   // with a tinydiarize model
}

// One token of a segment, special tokens such as `[_BEG_]` and timestamps included, as whisper.cpp gives them.
Whisper_Token :: struct {
    id: s32;
    text: string;
    probability: float32;
    log_probability: float32;
    start_ms: int;             // with `token_timestamps`; -1 otherwise
    end_ms: int;
}

// Frees a [Transcript] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_transcript :: (transcript: *Transcript) {
    if !transcript.allocator.proc return;
    push_allocator(transcript.allocator);
    for transcript.segments {
        free(it.text);
        for token: it.tokens free(token.text);
        array_free(it.tokens);
    }
    array_free(transcript.segments);
    transcript.* = .{};
}

// Transcribes `samples`, 16 kHz mono float32 in [-1, 1]. The result comes from `context.allocator`; release it with
// [free_transcript]. Fails with `.INVALID_INPUT` for an unknown language or no audio, or `.FAILED`.
transcribe :: (whisper: *Whisper, samples: [] float32, options := Transcribe_Options.{}) -> Transcript, Whisper_Error {
    Nothing :: struct {}
    nothing: Nothing;
    result, error := transcribe(whisper, samples, options, *nothing);
    return result, error;
}

// Transcribes `samples` as above, calling back as it goes. All three are optional:
// - `on_progress(user, percent)`, from 0 to 100, on this thread;
// - `on_segment(user, segment)` for each new segment as soon as it's done, on this thread. The segment is a view,
//   valid during the call; the same segments are in the transcript afterwards;
// - `should_abort(user)`, asked often; return true to stop, and [transcribe] fails with `.ABORTED`. It's called from
//   ggml's worker threads too, possibly several at once, each with a context of its own, so keep it to reading a flag.
transcribe :: (whisper: *Whisper, samples: [] float32, options: Transcribe_Options, user: *$T,
               on_progress: (user: *T, percent: int) = null,
               on_segment: (user: *T, segment: Whisper_Segment) = null,
               should_abort: (user: *T) -> bool = null) -> Transcript, Whisper_Error {
    if !whisper || !whisper.handle return .{}, fail(.INVALID_INPUT, "the model isn't open");
    if !samples.count return .{}, fail(.INVALID_INPUT, "no audio");
    language := options.language;
    if language != "auto" && C.whisper_lang_id(temp_c_string(language)) < 0 return .{}, fail(.INVALID_INPUT, "unknown language \"%\"", language);
    if !whisper.multilingual && language != "en" && language != "auto" return .{}, fail(.INVALID_INPUT, "this model is English-only, so it can't take \"%\"", language);
    if !whisper.multilingual && options.translate return .{}, fail(.INVALID_INPUT, "this model is English-only, so it can't translate");
    sync_logging();

    params := C.whisper_full_default_params_by_ref(ifx options.strategy == .GREEDY then .GREEDY else .BEAM_SEARCH);
    defer C.whisper_free_params(params);
    apply(params, options);

    Thunk :: struct {
        caller: *#Context;
        user: *T;
        // Not the arguments' own names: the official compiler takes the name in type_of for the member itself.
        progress_call: type_of(on_progress);
        segment_call: type_of(on_segment);
        abort_call: type_of(should_abort);
        aborted: bool;
        allocator: Allocator;
    }
    thunk := Thunk.{caller = *context, user = user, progress_call = on_progress, segment_call = on_segment, abort_call = should_abort};
    thunk.allocator = context.allocator;

    progress :: (ctx: *C.whisper_context, state: *C.whisper_state, percent: s32, data: *void) #c_call {
        t := cast(*Thunk) data;
        push_context t.caller.* { t.progress_call(t.user, percent); }
    }
    segment :: (ctx: *C.whisper_context, state: *C.whisper_state, n_new: s32, data: *void) #c_call {
        t := cast(*Thunk) data;
        push_context t.caller.* {
            total := C.whisper_full_n_segments_from_state(state);
            for i: total - n_new..total - 1 {
                s := read_segment(ctx, state, i,, temp);
                t.segment_call(t.user, s);
            }
        }
    }
    encoder_begin :: (ctx: *C.whisper_context, state: *C.whisper_state, data: *void) -> bool #c_call {
        t := cast(*Thunk) data;
        if t.aborted return false;
        stop := false;
        push_context t.caller.* { stop = t.abort_call(t.user); }
        if stop t.aborted = true;
        return !stop;
    }
    abort :: (data: *void) -> bool #c_call {
        t := cast(*Thunk) data;
        if t.aborted return true;
        stop := false;
        with_fresh_context(#code { stop = t.abort_call(t.user); });
        if stop t.aborted = true;
        return stop;
    }
    if on_progress { params.progress_callback = progress; params.progress_callback_user_data = *thunk; }
    if on_segment { params.new_segment_callback = segment; params.new_segment_callback_user_data = *thunk; }
    if should_abort {
        params.encoder_begin_callback = encoder_begin;
        params.encoder_begin_callback_user_data = *thunk;
        params.abort_callback = abort;
        params.abort_callback_user_data = *thunk;
    }

    state := C.whisper_init_state(whisper.handle);
    if !state return .{}, fail(.FAILED, "whisper.cpp couldn't make a state for this model");
    defer C.whisper_free_state(state);
    code := C.whisper_jai_full_with_state(whisper.handle, state, params, samples.data, cast(s32) samples.count);
    if thunk.aborted return .{}, fail(.ABORTED, "stopped by should_abort", code = code);
    if code != 0 return .{}, fail(.FAILED, "whisper_full failed with code %", code, code = code);

    transcript: Transcript;
    transcript.allocator = context.allocator;
    count := C.whisper_full_n_segments_from_state(state);
    transcript.segments = NewArray(count, Whisper_Segment);
    for *transcript.segments it.* = read_segment(whisper.handle, state, cast(s32) it_index);
    transcript.language = to_string(C.whisper_lang_str(C.whisper_full_lang_id_from_state(state)));
    return transcript, .{};
}

#scope_module
apply :: (p: *C.whisper_full_params, o: Transcribe_Options) {
    if o.threads > 0 p.n_threads = cast(s32) o.threads;
    p.offset_ms = cast(s32) o.offset_ms;
    p.duration_ms = cast(s32) o.duration_ms;
    p.translate = o.translate;
    p.no_context = o.no_context;
    p.no_timestamps = !o.timestamps;
    p.single_segment = o.single_segment;
    p.print_special = false;
    p.print_progress = false;
    p.print_realtime = false;
    p.print_timestamps = false;
    p.token_timestamps = o.token_timestamps;
    p.max_len = cast(s32) o.max_segment_length;
    p.split_on_word = o.split_on_word;
    p.max_tokens = cast(s32) o.max_segment_tokens;
    if o.initial_prompt p.initial_prompt = temp_c_string(o.initial_prompt);
    p.language = temp_c_string(o.language);
    p.detect_language = false;
    p.suppress_blank = o.suppress_blank;
    p.suppress_nst = o.suppress_non_speech;
    p.temperature = cast(float32) o.temperature;
    p.temperature_inc = cast(float32) o.temperature_increment;
    p.entropy_thold = cast(float32) o.entropy_threshold;
    p.logprob_thold = cast(float32) o.logprob_threshold;
    p.no_speech_thold = cast(float32) o.no_speech_threshold;
    p.greedy.best_of = cast(s32) o.best_of;
    p.beam_search.beam_size = cast(s32) o.beam_size;
}

// Segment `i` of `state`, copied into `context.allocator`.
read_segment :: (ctx: *C.whisper_context, state: *C.whisper_state, i: s32) -> Whisper_Segment {
    s: Whisper_Segment;
    s.start_ms = cast(int) C.whisper_full_get_segment_t0_from_state(state, i) * 10;
    s.end_ms = cast(int) C.whisper_full_get_segment_t1_from_state(state, i) * 10;
    s.text = copy_string(to_string(C.whisper_full_get_segment_text_from_state(state, i)));
    s.no_speech_probability = C.whisper_full_get_segment_no_speech_prob_from_state(state, i);
    s.speaker_turn_next = C.whisper_full_get_segment_speaker_turn_next_from_state(state, i);
    n := C.whisper_full_n_tokens_from_state(state, i);
    s.tokens = NewArray(n, Whisper_Token);
    for *s.tokens {
        data: C.whisper_token_data;
        C.whisper_jai_token_data(state, i, cast(s32) it_index, *data);
        it.id = data.id;
        it.text = copy_string(to_string(C.whisper_full_get_token_text_from_state(ctx, state, i, cast(s32) it_index)));
        it.probability = data.p;
        it.log_probability = data.plog;
        it.start_ms = ifx data.t0 >= 0 then cast(int) data.t0 * 10 else -1;
        it.end_ms = ifx data.t1 >= 0 then cast(int) data.t1 * 10 else -1;
    }
    return s;
}

// Runs `body` in a context of its own, with temporary storage, for callbacks on threads whisper.cpp or ggml made.
with_fresh_context :: (body: Code) #expand {
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();
        #insert body;
    }
}
#scope_export

// Splits `text` into the model's tokens. The list comes from `context.allocator`. Empty, with an error, if the model
// isn't open.
tokenize :: (whisper: Whisper, text: string) -> [] s32, error: string {
    if !whisper.handle return .[], "whisper: the model isn't open";
    if !text return .[], "";
    c := temp_c_string(text);
    needed := -C.whisper_tokenize(whisper.handle, c, null, 0);
    tokens := NewArray(max(needed, 0), s32);
    if needed > 0 {
        got := C.whisper_tokenize(whisper.handle, c, tokens.data, cast(s32) needed);
        if got != needed { array_free(tokens); return .[], tprint("whisper: tokenizing gave % tokens, expected %", got, needed); }
    }
    return tokens, "";
}

// The text of token `id`, borrowed from the model until [close]; empty for an id out of range.
token_text :: (whisper: Whisper, id: s32) -> string {
    if !whisper.handle || id < 0 || id >= whisper.vocabulary_size return "";
    return to_string(C.whisper_token_to_str(whisper.handle, id));
} @UseResult

// The model's end-of-text token, which ends every transcript's last segment.
end_of_text_token :: (whisper: Whisper) -> s32 {
    if !whisper.handle return -1;
    return C.whisper_token_eot(whisper.handle);
} @UseResult

// The first timestamp token: ids from here on stand for times, 20 ms apart.
first_timestamp_token :: (whisper: Whisper) -> s32 {
    if !whisper.handle return -1;
    return C.whisper_token_beg(whisper.handle);
} @UseResult

// The id of a language code such as "en" or "de", or -1 for one whisper doesn't know.
whisper_language_id :: (code: string) -> int {
    return C.whisper_lang_id(temp_c_string(code));
} @UseResult

// The code of language `id`, such as "en", or "" for none. Static.
whisper_language_code :: (id: int) -> string {
    if id < 0 || id > C.whisper_lang_max_id() return "";
    return to_string(C.whisper_lang_str(cast(s32) id));
} @UseResult

// The English name of language `id`, such as "english", or "" for none. Static.
whisper_language_name :: (id: int) -> string {
    if id < 0 || id > C.whisper_lang_max_id() return "";
    return to_string(C.whisper_lang_str_full(cast(s32) id));
} @UseResult

// The number of languages whisper knows; ids go from 0 to this minus one.
whisper_language_count :: () -> int {
    return C.whisper_lang_max_id() + 1;
} @UseResult
