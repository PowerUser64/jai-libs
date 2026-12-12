// Typed configuration, in Jai strings. Each struct mirrors the C struct of the same purpose member for member, with the
// same member names, so upstream's documentation applies directly. An empty string means "not set". Numbers left at 0
// get upstream's defaults, except where a default below says otherwise. Whole numbers are `int` here, and checked on the
// way to C.

Sherpa_Feature_Config :: struct {
    sample_rate: int = 16000; // of the model; audio at any other rate is resampled for you
    feature_dim: int = 80;
}

Homophone_Replacer_Config :: struct {
    dict_dir, lexicon, rule_fsts: string;
}

// ---- Streaming recognition --------------------------------------------------------------------------------------

Online_Model_Config :: struct {
    transducer: struct {
        encoder, decoder, joiner: string;
    };
    paraformer: struct {
        encoder, decoder: string;
    };
    zipformer2_ctc: struct {
        model: string;
    };
    nemo_ctc: struct {
        model: string;
    };
    t_one_ctc: struct {
        model: string;
    };
    tokens: string;
    num_threads: int = 1;
    provider: string = "cpu";
    debug: bool;
    model_type: string; // leave empty to read it from the model's metadata
    modeling_unit: string; // for hotwords: cjkchar, bpe or cjkchar+bpe
    bpe_vocab: string;
    tokens_buf: string; // the contents of tokens.txt, instead of `tokens`
}

Online_Recognizer_Config :: struct {
    feat_config: Sherpa_Feature_Config;
    model_config: Online_Model_Config;
    decoding_method: string = "greedy_search"; // or modified_beam_search
    max_active_paths: int = 4;

    // Endpointing splits a long stream into utterances; see [is_endpoint].
    enable_endpoint: bool = true;
    rule1_min_trailing_silence: float32 = 2.4;
    rule2_min_trailing_silence: float32 = 1.2;
    rule3_min_utterance_length: float32 = 20;

    hotwords_file: string;
    hotwords_buf: string; // the contents of a hotwords file, instead of `hotwords_file`
    hotwords_score: float32 = 1.5;
    ctc_fst_decoder_config: struct {
        graph: string;
        max_active: int;
    };
    rule_fsts, rule_fars: string;
    blank_penalty: float32;
    hr: Homophone_Replacer_Config;
}

// ---- Non-streaming recognition ----------------------------------------------------------------------------------

Offline_Model_Config :: struct {
    transducer: struct {
        encoder, decoder, joiner: string;
    };
    paraformer: struct {
        model: string;
    };
    nemo_ctc: struct {
        model: string;
    };
    whisper: struct {
        encoder, decoder: string;
        language: string; // empty: detect it, on multilingual models
        task: string = "transcribe";
        tail_paddings: int = -1;
        enable_token_timestamps, enable_segment_timestamps: bool;
    };
    tdnn: struct {
        model: string;
    };
    tokens: string;
    num_threads: int = 1;
    debug: bool;
    provider: string = "cpu";
    model_type: string;
    modeling_unit: string;
    bpe_vocab: string;
    telespeech_ctc: string;
    sense_voice: struct {
        model, language: string;
        use_itn: bool = true;
    };
    moonshine: struct {
        preprocessor, encoder, uncached_decoder, cached_decoder, merged_decoder: string;
    };
    fire_red_asr: struct {
        encoder, decoder: string;
    };
    dolphin: struct {
        model: string;
    };
    zipformer_ctc: struct {
        model: string;
    };
    canary: struct {
        encoder, decoder, src_lang, tgt_lang: string;
        use_pnc: bool = true;
    };
    wenet_ctc: struct {
        model: string;
    };
    omnilingual: struct {
        model: string;
    };
    medasr: struct {
        model: string;
    };
    funasr_nano: struct {
        encoder_adaptor, llm, embedding, tokenizer, system_prompt, user_prompt: string;
        max_new_tokens: int;
        temperature, top_p: float32;
        seed: int;
        language: string;
        itn: bool = true;
        hotwords: string;
    };
    fire_red_asr_ctc: struct {
        model: string;
    };
    qwen3_asr: struct {
        conv_frontend, encoder, decoder, tokenizer: string;
        max_total_len, max_new_tokens: int;
        temperature, top_p: float32;
        seed: int;
        hotwords: string;
    };
    cohere_transcribe: struct {
        encoder, decoder, language: string;
        use_punct, use_itn: bool = true;
    };
}

Offline_Recognizer_Config :: struct {
    feat_config: Sherpa_Feature_Config;
    model_config: Offline_Model_Config;
    lm_config: struct {
        model: string;
        scale: float32;
    };
    decoding_method: string = "greedy_search"; // or modified_beam_search
    max_active_paths: int = 4;
    hotwords_file: string;
    hotwords_score: float32 = 1.5;
    rule_fsts, rule_fars: string;
    blank_penalty: float32;
    hr: Homophone_Replacer_Config;
    ctc_fst_decoder_config: struct {
        graph: string;
        max_active: int;
    };
}

// ---- Keyword spotting -------------------------------------------------------------------------------------------

Keyword_Spotter_Config :: struct {
    feat_config: Sherpa_Feature_Config;
    model_config: Online_Model_Config;
    max_active_paths: int = 4;
    num_trailing_blanks: int = 1;
    keywords_score: float32 = 1;
    keywords_threshold: float32 = 0.25;
    keywords_file: string;
    keywords_buf: string; // the contents of a keywords file, instead of `keywords_file`
}

// ---- Voice activity detection -----------------------------------------------------------------------------------

Vad_Model_Config :: struct {
    model: string;
    threshold: float32 = 0.5;
    min_silence_duration: float32 = 0.5; // seconds
    min_speech_duration: float32 = 0.25; // seconds
    window_size: int; // samples; 0 picks the model's own: 512 for Silero, 256 for TEN
    max_speech_duration: float32 = 20; // seconds
}

Vad_Config :: struct {
    silero_vad: Vad_Model_Config;
    ten_vad: Vad_Model_Config;
    sample_rate: int = 16000;
    num_threads: int = 1;
    provider: string = "cpu";
    debug: bool;
}

// ---- Text to speech ---------------------------------------------------------------------------------------------

Tts_Model_Config :: struct {
    vits: struct {
        model, lexicon, tokens, data_dir: string;
        noise_scale, noise_scale_w: float32;
        length_scale: float32;
        dict_dir: string;
    };
    num_threads: int = 1;
    debug: bool;
    provider: string = "cpu";
    matcha: struct {
        acoustic_model, vocoder, lexicon, tokens, data_dir: string;
        noise_scale, length_scale: float32;
        dict_dir: string;
    };
    kokoro: struct {
        model, voices, tokens, data_dir: string;
        length_scale: float32;
        dict_dir, lexicon, lang: string;
    };
    kitten: struct {
        model, voices, tokens, data_dir: string;
        length_scale: float32;
        lexicon: string;
    };
    zipvoice: struct {
        tokens, encoder, decoder, vocoder, data_dir, lexicon: string;
        feat_scale, t_shift, target_rms, guidance_scale: float32;
    };
    pocket: struct {
        lm_flow, lm_main, encoder, decoder, text_conditioner, vocab_json, token_scores_json: string;
        voice_embedding_cache_capacity: int;
    };
    supertonic: struct {
        duration_predictor, text_encoder, vector_estimator, vocoder, tts_json, unicode_indexer, voice_style: string;
    };
}

Tts_Config :: struct {
    model: Tts_Model_Config;
    rule_fsts, rule_fars: string;
    max_num_sentences: int = 1; // how many sentences to synthesize at a time
    silence_scale: float32 = 0.2;
}

// ---- Speakers ---------------------------------------------------------------------------------------------------

Speaker_Embedding_Config :: struct {
    model: string;
    num_threads: int = 1;
    debug: bool;
    provider: string = "cpu";
}

// ---- Finding the files in a model folder ------------------------------------------------------------------------

// These read the files that upstream's model archives contain, and work out which kind of model it is. The result is a
// plain struct, so change anything you like before opening it. Its strings are temporary, whatever `context.allocator`
// is, because nothing could tell them from strings you assign yourself in order to free them: open the recognizer, which
// copies what it keeps, before the next `reset_temporary_storage`. On failure `error` says what was missing.
//
// When a folder has a model both in 32-bit floats and quantized (`.int8.onnx`), they take the floats, and the quantized one
// with `prefer_int8 = true`. With only one of the two, they take that. Quantized models are smaller and quicker, but what
// they give can depend on the processor: a streaming one has lost words on one computer and not on others. See the README.

offline_config_from_folder :: (folder: string, prefer_int8 := false) -> Offline_Recognizer_Config, error: string {
    c: Offline_Recognizer_Config;
    d := scan(folder, prefer_int8);
    if !d.names.count return c, tprint("cannot read the model folder %", folder);
    c.model_config.tokens = d.tokens;
    m := *c.model_config;

    encoder := pick(d, "encoder");
    decoder := pick(d, "decoder");
    joiner := pick(d, "joiner");
    single := pick(d, "model");
    kind := to_lower_copy(path_filename(trim_right(folder, "/\\")));

    if pick(d, "preprocess") {
        m.moonshine.preprocessor = pick(d, "preprocess");
        m.moonshine.encoder = pick(d, "encode");
        m.moonshine.uncached_decoder = pick(d, "uncached");
        m.moonshine.cached_decoder = pick(d, "cached_decode", except = "uncached");
        m.moonshine.merged_decoder = pick(d, "merged");
        if !m.moonshine.encoder return c, tprint("% looks like Moonshine, but has no encoder", folder);
    } else if encoder && decoder && joiner {
        m.transducer.encoder, m.transducer.decoder, m.transducer.joiner = encoder, decoder, joiner;
    } else if encoder && decoder {
        if contains(kind, "canary") {
            m.canary.encoder, m.canary.decoder = encoder, decoder;
        } else if contains(kind, "fire") {
            m.fire_red_asr.encoder, m.fire_red_asr.decoder = encoder, decoder;
        } else if contains(kind, "cohere") {
            m.cohere_transcribe.encoder, m.cohere_transcribe.decoder = encoder, decoder;
        } else {
            m.whisper.encoder, m.whisper.decoder = encoder, decoder;
        }
    } else if single {
        if contains(kind, "sense") m.sense_voice.model = single;
        else if contains(kind, "paraformer") m.paraformer.model = single;
        else if contains(kind, "nemo") || contains(kind, "citrinet") m.nemo_ctc.model = single;
        else if contains(kind, "tdnn") m.tdnn.model = single;
        else if contains(kind, "wenet") m.wenet_ctc.model = single;
        else if contains(kind, "dolphin") m.dolphin.model = single;
        else if contains(kind, "omnilingual") m.omnilingual.model = single;
        else if contains(kind, "medasr") m.medasr.model = single;
        else if contains(kind, "fire") && contains(kind, "ctc") m.fire_red_asr_ctc.model = single;
        else if contains(kind, "telespeech") m.telespeech_ctc = single;
        else if contains(kind, "zipformer") && contains(kind, "ctc") m.zipformer_ctc.model = single;
        else return c, tprint("% has one model file, and its name does not say which kind of model it is. Set the member of model_config yourself.", folder);
    } else {
        return c, tprint("% has no model files this can recognize", folder);
    }
    if !d.tokens return c, tprint("% has no tokens.txt", folder);
    return c, "";
}

online_config_from_folder :: (folder: string, prefer_int8 := false) -> Online_Recognizer_Config, error: string {
    c: Online_Recognizer_Config;
    d := scan(folder, prefer_int8);
    if !d.names.count return c, tprint("cannot read the model folder %", folder);
    c.model_config.tokens = d.tokens;
    m := *c.model_config;

    encoder := pick(d, "encoder");
    decoder := pick(d, "decoder");
    joiner := pick(d, "joiner");
    single := pick(d, "model");
    kind := to_lower_copy(path_filename(trim_right(folder, "/\\")));

    if encoder && decoder && joiner {
        m.transducer.encoder, m.transducer.decoder, m.transducer.joiner = encoder, decoder, joiner;
    } else if encoder && decoder {
        m.paraformer.encoder, m.paraformer.decoder = encoder, decoder;
    } else if single {
        if contains(kind, "nemo") m.nemo_ctc.model = single;
        else if contains(kind, "t-one") || contains(kind, "t_one") m.t_one_ctc.model = single;
        else m.zipformer2_ctc.model = single;
    } else {
        return c, tprint("% has no model files this can recognize", folder);
    }
    if !d.tokens return c, tprint("% has no tokens.txt", folder);
    return c, "";
}

// `keywords_file` is set when the folder has a keywords.txt. Keywords are written as model tokens; see the README.
keyword_config_from_folder :: (folder: string, prefer_int8 := false) -> Keyword_Spotter_Config, error: string {
    c: Keyword_Spotter_Config;
    online, error := online_config_from_folder(folder, prefer_int8);
    if error return c, error;
    c.model_config = online.model_config;
    d := scan(folder, prefer_int8);
    for d.names if it == "keywords.txt" c.keywords_file = tprint("%/%", folder, it);
    return c, "";
}

// `model` is a Silero or TEN VAD .onnx file; which one is read from its name, and it's Silero unless the name says TEN.
vad_config_from_file :: (model: string) -> Vad_Config {
    c: Vad_Config;
    name := to_lower_copy(path_filename(model));
    if !contains(name, "silero") && contains(name, "ten") {
        c.ten_vad.model = model;
    } else {
        c.silero_vad.model = model;
    }
    return c;
}

// Recognizes VITS and Piper, Kokoro, Kitten, Supertonic and Pocket folders. Rule FSTs and FARs in the folder are used.
// Piper voices from upstream's tts-models release need a phoneme lexicon such as lexicon-en-us.txt beside the model.
tts_config_from_folder :: (folder: string, prefer_int8 := false) -> Tts_Config, error: string {
    c: Tts_Config;
    d := scan(folder, prefer_int8);
    if !d.names.count return c, tprint("cannot read the model folder %", folder);
    m := *c.model;
    kind := to_lower_copy(path_filename(trim_right(folder, "/\\")));

    file :: (d: Folder, wanted: string) -> string {
        for d.names if it == wanted return tprint("%/%", d.folder, it);
        return "";
    }
    has_text :: (d: Folder, wanted: string, suffix: string) -> string {
        for d.names if contains(to_lower_copy(it), wanted) && ends_with(it, suffix) return tprint("%/%", d.folder, it);
        return "";
    }
    lexicon := has_text(d, "lexicon", ".txt");
    data_dir := "";
    if is_folder(tprint("%/espeak-ng-data", folder)) data_dir = tprint("%/espeak-ng-data", folder);
    dict_dir := "";
    if is_folder(tprint("%/dict", folder)) dict_dir = tprint("%/dict", folder);

    if pick(d, "duration_predictor") {
        m.supertonic.duration_predictor = pick(d, "duration_predictor");
        m.supertonic.text_encoder = pick(d, "text_encoder");
        m.supertonic.vector_estimator = pick(d, "vector_estimator");
        m.supertonic.vocoder = pick(d, "vocoder");
        m.supertonic.tts_json = has_text(d, "tts", ".json");
        m.supertonic.unicode_indexer = has_text(d, "unicode_indexer", "");
        m.supertonic.voice_style = has_text(d, "voice", "");
    } else if pick(d, "lm_flow") {
        m.pocket.lm_flow = pick(d, "lm_flow");
        m.pocket.lm_main = pick(d, "lm_main");
        m.pocket.encoder = pick(d, "encoder");
        m.pocket.decoder = pick(d, "decoder");
        m.pocket.text_conditioner = pick(d, "text_conditioner");
        m.pocket.vocab_json = file(d, "vocab.json");
        m.pocket.token_scores_json = file(d, "token_scores.json");
    } else if file(d, "voices.bin") {
        if contains(kind, "kitten") {
            m.kitten.model, m.kitten.voices, m.kitten.tokens = pick(d, "model"), file(d, "voices.bin"), d.tokens;
            m.kitten.data_dir, m.kitten.lexicon = data_dir, lexicon;
        } else {
            m.kokoro.model, m.kokoro.voices, m.kokoro.tokens = pick(d, "model"), file(d, "voices.bin"), d.tokens;
            m.kokoro.data_dir, m.kokoro.lexicon, m.kokoro.dict_dir = data_dir, lexicon, dict_dir;
        }
    } else if d.only_model {
        m.vits.model, m.vits.tokens, m.vits.lexicon = d.only_model, d.tokens, lexicon;
        m.vits.data_dir, m.vits.dict_dir = data_dir, dict_dir;
        if !d.tokens return c, tprint("% has no tokens.txt", folder);
    } else {
        return c, tprint("% has no model files this can recognize; set the member of `model` yourself", folder);
    }
    c.rule_fsts = joined_with_suffix(d, ".fst");
    c.rule_fars = joined_with_suffix(d, ".far");
    return c, "";
}

// ---- Advanced: reaching the C API --------------------------------------------------------------------------------

// The C form of a config, for use with [Sherpa_C]. Its strings are temporary.
to_c :: (config: Offline_Recognizer_Config) -> C.OfflineRecognizerConfig {
    c: C.OfflineRecognizerConfig;
    fill(*c, config);
    return c;
} @UseResult

to_c :: (config: Online_Recognizer_Config) -> C.OnlineRecognizerConfig {
    c: C.OnlineRecognizerConfig;
    fill(*c, config);
    c.hotwords_buf_size = cast(s32) config.hotwords_buf.count;
    c.model_config.tokens_buf_size = cast(s32) config.model_config.tokens_buf.count;
    return c;
} @UseResult

to_c :: (config: Keyword_Spotter_Config) -> C.KeywordSpotterConfig {
    c: C.KeywordSpotterConfig;
    fill(*c, config);
    c.keywords_buf_size = cast(s32) config.keywords_buf.count;
    c.model_config.tokens_buf_size = cast(s32) config.model_config.tokens_buf.count;
    return c;
} @UseResult

to_c :: (config: Vad_Config) -> C.VadModelConfig {
    c: C.VadModelConfig;
    fill(*c, config);
    return c;
} @UseResult

to_c :: (config: Tts_Config) -> C.OfflineTtsConfig {
    c: C.OfflineTtsConfig;
    fill(*c, config);
    return c;
} @UseResult

#scope_module

// The first file a config names that isn't there, as an error, or "" if they all are. sherpa-onnx reports these only on
// stderr. Every string member names a file or folder, except those in NOT_PATHS. An unset one is empty.
config_problem :: (procedure: string, config: $T) -> string {
    named := 0;
    problem := missing_file(procedure, "", *config, cast(*Type_Info_Struct) type_info(T), *named);
    if problem return problem;
    if !named return tprint("sherpa-onnx.%: this config names no model files. Fill it in, or start from a *_config_from_folder procedure", procedure);
    return "";
}

missing_file :: (procedure: string, prefix: string, data: *void, info: *Type_Info_Struct, named: *int) -> string {
    for member: info.members {
        if member.offset_in_bytes < 0 continue;
        at := data + member.offset_in_bytes;
        if member.type.type == .STRUCT {
            problem := missing_file(procedure, ifx prefix then tprint("%.%", prefix, member.name) else member.name, at, cast(*Type_Info_Struct) member.type, named);
            if problem return problem;
        } else if member.type.type == .STRING {
            value := (cast(*string) at).*;
            if !value || array_find(NOT_PATHS, member.name) continue;
            named.* += 1;
            paths := string.[value];
            list: [] string = paths;
            if member.name == "rule_fsts" || member.name == "rule_fars" list = split(value, ",",, temp);
            for path: list if !file_exists(path) return tprint("sherpa-onnx.%: % names a file that isn't there: %", procedure, ifx prefix then tprint("%.%", prefix, member.name) else member.name, path);
        }
    }
    return "";
}

NOT_PATHS :: string.[
    "provider", "model_type", "modeling_unit", "decoding_method", "language", "lang", "task", "src_lang", "tgt_lang",
    "system_prompt", "user_prompt", "hotwords", "tokens_buf", "hotwords_buf", "keywords_buf",
];

// Converts a mirror struct to its C struct. Strings use temporary storage; the C library copies what it keeps.
fill :: (dest: *$D, source: $S) {
    copy_members(dest, cast(*Type_Info_Struct) type_info(D), *source, cast(*Type_Info_Struct) type_info(S));
}

copy_members :: (dest: *void, dest_info: *Type_Info_Struct, source: *void, source_info: *Type_Info_Struct) {
    for from: source_info.members {
        if from.offset_in_bytes < 0 continue;
        to: *Type_Info_Struct_Member;
        for *dest_info.members if it.name == from.name {
            to = it;
            break;
        }
        assert(to != null, "sherpa-onnx: % has no member %", dest_info.name, from.name);
        a := source + from.offset_in_bytes;
        b := dest + to.offset_in_bytes;
        tag := from.type.type;
        if tag == .STRING {
            s := (cast(*string) a).*;
            if s.count {
                (cast(**u8) b).* = temp_c_string(s);
            }
        } else if tag == .BOOL {
            (cast(*s32) b).* = cast(s32) ifx (cast(*bool) a).* then 1 else 0;
        } else if tag == .INTEGER {
            assert(to.type.runtime_size == size_of(s32));
            value := (cast(*int) a).*;
            assert(value >= S32_MIN && value <= S32_MAX, "sherpa-onnx: % is too large for %", value, from.name);
            (cast(*s32) b).* = cast,trunc(s32) value;
        } else if tag == .FLOAT {
            assert(from.type.runtime_size == to.type.runtime_size);
            memcpy(b, a, from.type.runtime_size);
        } else if tag == .STRUCT {
            copy_members(b, cast(*Type_Info_Struct) to.type, a, cast(*Type_Info_Struct) from.type);
        } else {
            assert(false, "sherpa-onnx: unsupported config member %", from.name);
        }
    }
}

#scope_file

Folder :: struct {
    folder: string;
    names: [] string; // file names without a path
    tokens: string; // full path
    only_model: string; // full path, when exactly one model is there
    prefer_int8: bool;
}

is_folder :: (path: string) -> bool {
    is_dir, ok := is_directory(path);
    return ok && is_dir;
}

scan :: (folder: string, prefer_int8: bool) -> Folder {
    d: Folder;
    d.folder = trim_right(folder, "/\\");
    d.prefer_int8 = prefer_int8;
    if !is_folder(d.folder) return d;

    names: [..] string;
    {
        push_allocator(temp);
        for file_list(d.folder) array_add(*names, copy_temporary_string(path_filename(it)));
    }
    d.names = names;

    for names {
        if it == "tokens.txt" || ends_with(it, "-tokens.txt") d.tokens = tprint("%/%", d.folder, it);
    }
    plain, quantized: string;
    plain_count, quantized_count := 0, 0;
    for names {
        if !ends_with(it, ".onnx") continue;
        if ends_with(it, ".int8.onnx") || ends_with(it, "-int8.onnx") {
            quantized = it;
            quantized_count += 1;
        } else {
            plain = it;
            plain_count += 1;
        }
    }
    if plain_count == 1 && (quantized_count == 0 || !prefer_int8) {
        d.only_model = tprint("%/%", d.folder, plain);
    } else if quantized_count == 1 && (plain_count <= 1) {
        d.only_model = tprint("%/%", d.folder, quantized);
    }
    return d;
}

// The .onnx file whose name contains `needle`, or "". Honors prefer_int8, falling back on the other kind.
pick :: (d: Folder, needle: string, except := "") -> string {
    plain, quantized: string;
    for d.names {
        lower := to_lower_copy(it);
        if !ends_with(it, ".onnx") || !contains(lower, needle) continue;
        if except && contains(lower, except) continue;
        if contains(it, "int8") quantized = it;
        else plain = it;
    }
    best := ifx d.prefer_int8 then quantized else plain;
    if !best best = ifx d.prefer_int8 then plain else quantized;
    if !best return "";
    return tprint("%/%", d.folder, best);
}

joined_with_suffix :: (d: Folder, suffix: string) -> string {
    out := "";
    for d.names {
        if !ends_with(it, suffix) continue;
        path := tprint("%/%", d.folder, it);
        out = ifx out then tprint("%,%", out, path) else path;
    }
    return out;
}

trim_right :: (s: string, chars: string) -> string {
    result := s;
    while result.count {
        last := result[result.count - 1];
        found := false;
        for chars if it == last found = true;
        if !found break;
        result.count -= 1;
    }
    return result;
}

to_lower_copy :: (s: string) -> string {
    out := copy_temporary_string(s);
    for *out if it.* >= #char "A" && it.* <= #char "Z" it.* += 32;
    return out;
}
