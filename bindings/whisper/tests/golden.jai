// What upstream's own whisper-cli (whisper.cpp 1.9.6, built from its release tarball with its bundled ggml, which is
// ggml 1.0.0 as here, with GGML_CPU_ALL_VARIANTS) prints for samples/jfk.wav with ggml-tiny.en.bin and 4 threads:
//   GREEDY          whisper-cli -m ggml-tiny.en.bin -f jfk.wav -t 4 -bs 1 -np
//   GREEDY_TOKENS_* the same with -ojf: every token of the JSON it writes, with token-level timestamps
//   BEAM            -bs 5 (beam search, whisper-cli's default)
//   WORDS           -bs 1 -ml 1 -sow: one segment per word, from token-level timestamps
//   UNTIMED         -bs 1 -nt
// Times are whisper-cli's, in milliseconds. Texts are each segment's text as printed after `]  `, leading space included.

Golden_Segment :: struct { start_ms: int; end_ms: int; text: string; }
Golden_Token :: struct { id: s32; text: string; p: float32; start_ms: int; end_ms: int; }

GREEDY :: Golden_Segment.[
    .{0, 8000, " And so my fellow Americans ask not what your country can do for you"},
    .{8000, 11000, " ask what you can do for your country."},
];

BEAM :: Golden_Segment.[
    .{0, 7960, " And so my fellow Americans ask not what your country can do for you"},
    .{7960, 10760, " ask what you can do for your country."},
];

WORDS :: Golden_Segment.[
    .{0, 320, ""},
    .{320, 400, " And"},
    .{400, 690, " so"},
    .{690, 940, " my"},
    .{940, 1750, " fellow"},
    .{1750, 3290, " Americans"},
    .{3290, 4000, " ask"},
    .{4000, 5410, " not"},
    .{5410, 5650, " what"},
    .{5650, 5970, " your"},
    .{5970, 6340, " country"},
    .{6340, 6670, " can"},
    .{6670, 6880, " do"},
    .{6880, 7010, " for"},
    .{7010, 8000, " you"},
    .{8000, 8340, " ask"},
    .{8340, 8720, " what"},
    .{8720, 9030, " you"},
    .{9030, 9370, " can"},
    .{9370, 9540, " do"},
    .{9540, 9850, " for"},
    .{9850, 10100, " your"},
    .{10100, 11000, " country."},
];

GREEDY_TOKENS_0 :: Golden_Token.[
    .{50363, "[_BEG_]", 0.831541, 0, 0},
    .{843, " And", 0.658894, 320, 400},
    .{523, " so", 0.97206, 400, 520},
    .{616, " my", 0.554181, 690, 940},
    .{5891, " fellow", 0.999125, 940, 1750},
    .{3399, " Americans", 0.856942, 1750, 2110},
    .{1265, " ask", 0.586197, 3290, 3650},
    .{407, " not", 0.815319, 4000, 4300},
    .{644, " what", 0.75111, 5410, 5570},
    .{534, " your", 0.9711, 5650, 5830},
    .{1499, " country", 0.98317, 5970, 6340},
    .{460, " can", 0.950398, 6340, 6650},
    .{466, " do", 0.988885, 6670, 6880},
    .{329, " for", 0.913297, 6880, 6900},
    .{345, " you", 0.962085, 7010, 7550},
    .{50763, "[_TT_400]", 0.0156846, 8000, 8000},
];

GREEDY_TOKENS_1 :: Golden_Token.[
    .{1265, " ask", 0.804038, 8310, 8310},
    .{644, " what", 0.991669, 8340, 8720},
    .{345, " you", 0.993779, 8720, 9030},
    .{460, " can", 0.997307, 9030, 9240},
    .{466, " do", 0.998458, 9370, 9540},
    .{329, " for", 0.998273, 9540, 9850},
    .{534, " your", 0.996098, 9850, 10100},
    .{1499, " country", 0.999184, 10100, 11000},
    .{13, ".", 0.617474, 11000, 11000},
    .{50913, "[_TT_550]", 0.250007, 11000, 11000},
];

UNTIMED :: " And so my fellow Americans ask not what your country can do for you, ask what you can do for your country.";
