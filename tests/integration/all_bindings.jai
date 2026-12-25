// Final integration test: every binding and every pure-Jai library in one program, on one link line, working together.
// A clash between the bindings' symbols or C++ runtimes shows up here as a link failure or a crash.
//
// Run with `jaic build.jai -interp -- integration`, or by hand from the repo root:
//   jaic tests/integration/all_bindings.jai -import_dir bindings -import_dir libs -exe tests/integration/all_bindings.bin
// It runs from any folder: the files it writes go beside the program, and it finds the repository from there.
//
// sherpa-onnx, whisper and llama run their model checks when their models are present (`tools/fetch_model.jai` in each,
// `vad` for sherpa-onnx), in bindings/<name>/models or in SHERPA_ONNX_MODELS, WHISPER_MODELS and LLAMA_MODELS. Otherwise
// they're skipped, and the last lines say so. With JAI_LIBS_REQUIRE_MODELS set, as in CI, a missing model is a failure.
//
// Each test is named for the libraries it checks, and the last one compares those names with the repository's folders,
// so a library that isn't in this program, or whose test isn't called, fails it.
//
// Not here: the format bindings lv2, vst3, clap and audio-unit, which are types for building plugins; audio-plugin's
// GUI; and ports/staffpad-timestretch, which is GPL (see the root README).
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "System";
#import "Atomics";
#import "Extensions/Environment";
Blake3 :: #import "blake3";
Sqlite :: #import "sqlite";
Vector :: #import "sqlite/vector";
Llvm   :: #import "llvm-faust";
Sherpa :: #import "sherpa-onnx";
Faust  :: #import "faust";
Soloud :: #import "soloud";
Soxr   :: #import "soxr";
Loudness :: #import "ebur128";
Zstd   :: #import "zstd";
Box2d  :: #import "box2d";
Tree_Sitter :: #import "tree-sitter";
Sodium :: #import "sodium";
Tags   :: #import "taglib";
TagC   :: #import "taglib/c";
Git2   :: #import "git2";
Ort    :: #import "onnxruntime";
Print  :: #import "chromaprint";
Audio  :: #import "miniaudio";
Shape  :: #import "kbtextshape";
Ui     :: #import "dear-imgui";
Ui_Software :: #import "dear-imgui/software";
Opus   :: #import "opus";
Denoise :: #import "rnnoise";
Ggml   :: #import "ggml";
GgmlC  :: #import "ggml/c";
Whisper :: #import "whisper";
Llama  :: #import "llama";
// The pure-Jai libraries in libs/.
Plugin :: #import "audio-plugin";
Dsp    :: #import "dsp";
Font   :: #import "font";
Midi   :: #import "midi";
Uniform :: #import "uniform";
Realtime :: #import "realtime";
Shell  :: #import "shell";
Testkit :: #import "testkit";
#import "ffmpeg"; // imported plainly: `for frame: video_frames(*media)` needs it
#load "../../bindings/ffmpeg/examples/sample.jai";
#load "../loudness_match.jai";
#load "../number_checks.jai";

checks := 0;
failures := 0;
skips: [..] string;
messages: [..] string;  // what the running test has checked or skipped
covered: [..] string;   // the libraries tested so far, by folder name

// The folder holding this program, ending in a slash: tests/integration/ when built by build.jai. Files it writes go
// here, and the repository is found from here, so the program runs from any working directory.
HERE: string;
REPO: string;

check :: (ok: bool, what: string) {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    checks += 1;
    if !ok failures += 1;
    array_add(*messages, copy_string(what));
}

// A check that needs a model that isn't here.
skip :: (what: string) {
    if environment_variable("JAI_LIBS_REQUIRE_MODELS") { check(false, tprint("%, and JAI_LIBS_REQUIRE_MODELS is set", what)); return; }
    print("skip  %\n", what);
    array_add(*skips, copy_string(what));
    array_add(*messages, copy_string(what));
}

// Runs a test of `libraries`, folder names with spaces between, or names like sqlite/vector for part of one. It must
// check each: at least one message begins with the name and a colon.
run :: (libraries: string, test: ()) {
    messages.count = 0;
    test();
    for library: split(libraries, " ") {
        tested := false;
        for messages if begins_with(it, tprint("%:", library)) tested = true;
        if tested array_add(*covered, copy_string(library));
        else check(false, tprint("%: its test checks nothing", library));
    }
}

// BLAKE3 against the official vector for empty input.
test_blake3 :: () {
    check(Blake3.to_hex(Blake3.hash("")) == "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262", "blake3: official empty-input vector");
}

// SQLite computes, and stores a BLAKE3 digest as a blob that it returns intact.
test_sqlite :: () {
    db, err := Sqlite.open_sqlite(":memory:");
    check(err.kind == .NONE, "sqlite: open");
    defer Sqlite.close(*db);
    Sqlite.exec(db, "create table t(name text, digest blob)");
    digest := Blake3.hash("stored");
    view: [] u8 = digest;
    Sqlite.exec(db, "insert into t values (?, ?)", "stored", view);
    q := Sqlite.prepare(db, "select length(digest), hex(digest) from t where name = 'stored'");
    defer Sqlite.close(*q);
    has_row := Sqlite.step(q);
    check(has_row, "sqlite: row returned");
    check(Sqlite.column(q, 0, int) == 32, "sqlite: blob length");
    check(Sqlite.column(q, 1, string) == to_upper_copy(Blake3.to_hex(digest)), "sqlite: blob matches the digest");
}

// vec1 links beside every other binding: BLAKE3 digests become vectors, and the nearest one is found.
test_sqlite_vectors :: () {
    check(Vector.enable_sqlite_vectors().kind == .NONE, "sqlite/vector: enable vec1");
    db := Sqlite.open_sqlite(":memory:");
    defer Sqlite.close(*db);
    check(Vector.create_vector_table(db, "digests", .L2).kind == .NONE, "sqlite/vector: create a vector table");
    vectors: [3][8] float32;
    for * v, i: vectors {
        digest := Blake3.hash(tprint("vector %", i));
        for * v.* it.* = cast(float32) digest[it_index] / 255;
        check(Vector.insert_vector(db, "digests", i + 1, v.*).kind == .NONE, "sqlite/vector: insert");
    }
    query := vectors[1];
    query[0] += 0.01;
    hits, err := Vector.nearest(db, "digests", query, .{k = 1},, temp);
    check(err.kind == .NONE && hits.count == 1 && hits[0].rowid == 2, "sqlite/vector: nearest finds the vector it came from");
    info := Vector.vector_info(db);
    check(begins_with(info, "version 0.8"), tprint("sqlite/vector: %", info));
}

// LLVM builds and JIT-compiles a function, whose answer goes through the other bindings.
Add :: #type (a: s32, b: s32) -> s32 #c_call;

test_llvm :: () {
    jit, jit_error := Llvm.llvm_jit_create();
    check(!jit_error, "llvm-faust: create JIT");
    defer Llvm.close(*jit);
    ctx := jit.llvm_context;
    m := Llvm.module_create(ctx, "integration");
    defer Llvm.close(*m);
    b := Llvm.builder_create(ctx);
    defer Llvm.close(*b);
    i32 := Llvm.int_type(ctx, 32);
    add := Llvm.add_function(m, "add", Llvm.function_type(i32, .[i32, i32]));
    Llvm.position_at_end(b, Llvm.append_block(ctx, add, "entry"));
    Llvm.build_ret(b, Llvm.build_add(b, Llvm.function_param(add, 0), Llvm.function_param(add, 1), "sum"));
    check(!Llvm.verify_module(m), "llvm-faust: module verifies");
    add_error := Llvm.jit_add_module(*jit, *m);
    check(!add_error, "llvm-faust: JIT accepts module");
    fn, lookup_error := Llvm.jit_lookup(*jit, "add", Add);
    check(!lookup_error, "llvm-faust: lookup");
    check(fn(40, 2) == 42, "llvm-faust: JIT-compiled add(40, 2) == 42");
}

// sherpa-onnx's WAV code round-trips a known sine wave. No model is needed.
test_sherpa :: () {
    print("      sherpa-onnx % with onnxruntime %\n", Sherpa.sherpa_version(), Sherpa.sherpa_onnxruntime_version());
    N :: 1600;
    samples: [N] float32;
    for * samples it.* = cast(float32) (0.5 * sin(TAU64 * 440.0 * it_index / 16000.0));
    view: [] float32 = samples;
    encoded, encode_error := Sherpa.write_wave_to_memory(view, 16000,, temp);
    check(!encode_error, "sherpa-onnx: wave encoded");
    check(encoded.count > N, "sherpa-onnx: wave has data");
    wave, error := Sherpa.read_wave_from_memory(encoded);
    check(!error, "sherpa-onnx: wave decoded");
    defer Sherpa.close(*wave);
    check(wave.samples.count == N && wave.sample_rate == 16000, "sherpa-onnx: wave shape");
    largest: float32;
    for wave.samples largest = Testkit.max_or_nan(largest, abs(it - samples[it_index]));
    check(is_below(largest, 0.001), "sherpa-onnx: samples within 16-bit rounding");
}

// sherpa-onnx's neural networks run in this process beside onnxruntime's, ggml's and everyone's C++ runtimes: Silero's
// voice detector finds the speech in JFK's inaugural address. EXPECTED is what upstream's own build gives with the same
// settings (the sherpa-onnx 2.0.3 wheel from PyPI), in samples at 16 kHz: "And so my fellow Americans", "what your country
// can do for you", "ask what you can do for your country". The detector stays open while the other libraries run, and
// must hear the same at the end.
vad: Sherpa.Vad;
address: Sherpa.Sherpa_Wave;

hears_the_address :: (detector: Sherpa.Vad) -> bool, heard: string {
    EXPECTED :: int.[4576, 31968,  85984, 36576,  130528, 45472];   // start, length
    segments, error := Sherpa.find_speech(detector, address.samples);
    defer Sherpa.free_segments(*segments);
    same := error == "" && segments.count * 2 == EXPECTED.count;
    heard: String_Builder;
    for segments {
        if same && (it.start != EXPECTED[it_index * 2] || it.samples.count != EXPECTED[it_index * 2 + 1]) same = false;
        // Each segment holds the recording's own samples.
        if same && (!(address.samples[it.start + 1000] == it.samples[1000]) || it.samples[1000] == 0) same = false;
        print_to_builder(*heard, "% + %, ", it.start, it.samples.count);
    }
    return same, tprint("%1%2", builder_to_string(*heard,, temp), error);
}

test_sherpa_vad :: () {
    model := tprint("%/silero_vad_v5.onnx", model_folder("SHERPA_ONNX_MODELS", "sherpa-onnx"));
    wav := tprint("%/jfk.wav", model_folder("WHISPER_MODELS", "whisper"));
    if !file_exists(model) { skip(tprint("sherpa-onnx/vad: no %", model)); return; }
    if !file_exists(wav) { skip(tprint("sherpa-onnx/vad: no %", wav)); return; }
    wave_error, error: string;
    address, wave_error = Sherpa.read_wave(wav);
    check(wave_error == "" && address.samples.count == 176000 && address.sample_rate == 16000, "sherpa-onnx/vad: read jfk.wav, 11 s at 16 kHz");
    vad, error = Sherpa.open_vad(Sherpa.vad_config_from_file(model));
    check(error == "", tprint("sherpa-onnx/vad: open silero_vad_v5.onnx %", error));
    if wave_error || error return;
    same, heard := hears_the_address(vad);
    check(same, tprint("sherpa-onnx/vad: speech where upstream's build finds it (%)", heard));
    quiet := NewArray(3 * 16000, float32,, temp);
    silence, silence_error := Sherpa.find_speech(vad, quiet);
    check(silence_error == "" && silence.count == 0, "sherpa-onnx/vad: no speech in silence");
}

// After every other library has run: the detector opened before them, and one opened now.
test_sherpa_vad_again :: () {
    defer Sherpa.close(*address);
    defer Sherpa.close(*vad);
    if !vad.handle { skip("sherpa-onnx/vad-last: no detector from the first test"); return; }
    same, heard := hears_the_address(vad);
    check(same, tprint("sherpa-onnx/vad-last: the same speech after every other library has run (%)", heard));
    fresh, error := Sherpa.open_vad(Sherpa.vad_config_from_file(tprint("%/silero_vad_v5.onnx", model_folder("SHERPA_ONNX_MODELS", "sherpa-onnx"))));
    defer Sherpa.close(*fresh);
    if error { check(false, error); return; }
    same, heard = hears_the_address(fresh);
    check(same, tprint("sherpa-onnx/vad-last: and from a detector opened now (%)", heard));
}

// FFmpeg encodes a clip and decodes it again. Each decoded picture must be the one drawn, whose luma the BT.601 formula
// gives, and BLAKE3's digest of them all goes into SQLite.
test_ffmpeg :: () {
    set_ffmpeg_log_level(.ERROR);
    path := tprint("%.clip.mp4", HERE);
    write_error := write_sample_clip(path);
    check(write_error.code == 0, "ffmpeg: encoded a clip");
    defer file_delete(path);
    media, open_error := open_media(path);
    check(open_error.code == 0, "ffmpeg: reopened the clip");
    defer close(*media);
    WIDTH :: 320;
    HEIGHT :: 240;
    count := 0;
    worst_row: float64;
    luma: [..] u8;
    defer array_free(luma);
    h: Blake3.Hasher;
    Blake3.init(*h);
    for frame: video_frames(*media) {
        if frame.width != WIDTH || frame.height != HEIGHT || frame.pixel_format != .YUV420P break;
        for y: 0..HEIGHT - 1 {
            off: float64;
            row := array_view(plane_row(video_plane(frame, 0), y), 0, WIDTH);
            Blake3.update(*h, row);
            array_add(*luma, ..row);
            for x: 0..WIDTH - 1 {
                // What write_sample_clip draws.
                red   := (x + count * 4) & 255;
                green := (y + count * 2) & 255;
                blue  := (x + y) & 255;
                off += abs(row[x] - (16 + (65.481 * red + 128.553 * green + 24.966 * blue) / 255));
            }
            worst_row = Testkit.max_or_nan(worst_row, off / WIDTH);
        }
        count += 1;
    }
    check(count == 50, tprint("ffmpeg: decoded % video frames, expected 2 s at 25 fps", count));
    check(count && is_below(worst_row, 5), tprint("ffmpeg: every row of every decoded picture is the one drawn (the worst is off by % of 219 levels on average)", worst_row));

    db := Sqlite.open_sqlite(":memory:");
    defer Sqlite.close(*db);
    Sqlite.exec(db, "create table clips(frames int, digest text)");
    Sqlite.exec(db, "insert into clips values (?, ?)", count, Blake3.to_hex(Blake3.finalize(*h)));
    q := Sqlite.prepare(db, "select frames, digest from clips");
    defer Sqlite.close(*q);
    has_row := Sqlite.step(q);
    check(has_row && Sqlite.column(q, 0, int) == 50 && luma.count == 50 * WIDTH * HEIGHT && Sqlite.column(q, 1, string) == Blake3.to_hex(Blake3.hash(luma)),
          "ffmpeg: sqlite holds the digest of every decoded row");
}

// Faust compiles DSP through its own LLVM, with its embedded standard library, in the same process as the JIT above.
// Its output then travels: Faust -> sherpa-onnx writes a WAV -> FFmpeg decodes it -> BLAKE3 hashes the samples, which must
// be the digest of a sine worked out here.
test_faust :: () {
    print("      libfaust %\n", Faust.faust_version());
    gain, gain_error := Faust.compile_dsp("process = _ * 0.5;");
    check(!gain_error, "faust: compile a gain");
    defer Faust.close(*gain);
    input := float32.[1, 2, 3, 4];
    output: [4] float32;
    Faust.compute(*gain, .[input], .[output]);
    check(output[0] == 0.5 && output[3] == 2, "faust: gain applied to known input");

    // libfaust reports this with a C++ exception, which has to unwind in a program holding every binding's runtime.
    _, bad_error := Faust.compile_dsp("process = no_such_thing;");
    check(bad_error != "", "faust: a bad program gives an error");

    osc, osc_error := Faust.compile_dsp("import(\"stdfaust.lib\"); process = os.osc(440);");
    check(!osc_error, tprint("faust: stdfaust.lib usable without an install %", osc_error));
    defer Faust.close(*osc);
    RATE :: 48000;
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    no_inputs: [] [] float32;
    outputs: [1] [] float32;
    outputs[0] = samples;
    Faust.compute(*osc, no_inputs, outputs);
    faust_tone = array_copy(samples);
    peak: float32;
    crossings := 0;
    for samples {
        peak = Testkit.max_or_nan(peak, abs(it));
        if it_index && (samples[it_index - 1] < 0) != (it < 0) crossings += 1;
    }
    check(is_above(peak, 0.99) && is_at_most(peak, 1.001), "faust: oscillator peak near 1");
    check(abs(crossings - 880) <= 2, tprint("faust: one second at 440 Hz has about 880 zero crossings (%)", crossings));

    path := tprint("%.tone.wav", HERE);
    check(!Sherpa.write_wave(path, samples, RATE), "sherpa-onnx: wrote Faust's output as WAV");
    defer file_delete(path);
    set_ffmpeg_log_level(.ERROR);
    media, open_error := open_media(path);
    check(open_error.code == 0, "ffmpeg: opened that WAV");
    defer close(*media);
    decoded: [..] s16;
    defer array_free(decoded);
    for frame: audio_frames(*media) if frame.sample_format == .S16 array_add(*decoded, ..audio_samples(frame, s16));
    check(decoded.count == RATE, tprint("ffmpeg: decoded % 16-bit samples, expected %", decoded.count, RATE));
    sine_error: float64;
    for samples sine_error = Testkit.max_or_nan(sine_error, abs(it - sin(TAU64 * 440 * it_index / RATE)));
    check(is_below(sine_error, 0.001), tprint("faust: every sample is the sine's (within %)", sine_error));
    // sherpa-onnx writes 16 bits as x * 32767, truncated.
    written := NewArray(RATE, s16,, temp);
    for samples written[it_index] = cast(s16) (clamp(it, -1, 1) * 32767);
    digest := Blake3.to_hex(Blake3.hash(bytes_of(decoded)));
    check(digest == Blake3.to_hex(Blake3.hash(bytes_of(written))), tprint("faust: FFmpeg decodes exactly the samples that sherpa-onnx wrote (digest %)", digest));
}

bytes_of :: (samples: [] s16) -> [] u8 {
    bytes: [] u8;
    bytes.data = cast(*u8) samples.data;
    bytes.count = samples.count * size_of(s16);
    return bytes;
}

// SoLoud renders with no audio device, and its speech must be these words at this speed. The length (21230 samples at
// 11025 Hz) and how loud each eighth of it is come from upstream's synthesizer, tts.cpp and klatt.cpp, run by itself.
test_soloud :: () {
    engine: Soloud.Soloud;
    init_error := Soloud.init(*engine, .NULL_DRIVER, sample_rate = 48000, channels = 1);
    check(init_error.code == 0, "soloud: engine starts without an audio device");
    defer Soloud.close(*engine);

    speech, speech_error := Soloud.make_soloud_speech("all bindings together");
    check(speech_error.code == 0, "soloud: speech made");
    defer Soloud.close(*speech);
    Soloud.play(engine, speech);
    spoken := Soloud.render_until_finished(engine, max_seconds = 10);
    defer array_free(spoken);
    SECONDS :: 21230.0 / 11025;
    EIGHTHS :: float64.[0.1238, 0.0734, 0.1701, 0.1052, 0.0077, 0.1575, 0.1410, 0.1721];
    // render_until_finished stops at the end of a block, so it can be up to one early or late.
    check(is_at_most(abs(spoken.count - SECONDS * 48000), 2048), tprint("soloud: % s of speech, as upstream's synthesizer makes", spoken.count / 48000.0));
    match := loudness_match(spoken, cast(int) (SECONDS * 48000), EIGHTHS);
    check(is_above(match, 0.995), tprint("soloud: each eighth of it as loud as upstream's (cosine %)", match));
}

// Chromaprint matches a recording to a quieter copy of itself, and tells it apart from a different tone.
test_chromaprint :: () {
    print("      chromaprint %\n", Print.chromaprint_version());
    RATE :: 11025;
    N :: RATE * 10;
    tone :: (out: [] s16, hz_a: float64, hz_b: float64, gain: float64) {
        for * out {
            t := cast(float64) it_index / RATE;
            // Stepped between two pitches each half second, as a constant tone gives a featureless fingerprint.
            hz := ifx (cast(int) (t * 2)) % 2 == 0 then hz_a else hz_b;
            it.* = cast(s16) (gain * 20000 * sin(TAU64 * hz * t));
        }
    }
    original := NewArray(N, s16); defer array_free(original);
    quieter  := NewArray(N, s16); defer array_free(quieter);
    other    := NewArray(N, s16); defer array_free(other);
    tone(original, 440, 660, 1);
    tone(quieter,  440, 660, 0.5);
    tone(other,    311, 1244, 1);

    a, a_error := Print.fingerprint(original, RATE, 1);
    check(!a_error, "chromaprint: fingerprint made");
    defer Print.free_fingerprint(*a);
    b := Print.fingerprint(quieter, RATE, 1);
    defer Print.free_fingerprint(*b);
    c := Print.fingerprint(other, RATE, 1);
    defer Print.free_fingerprint(*c);
    same := Print.similarity(a.raw, b.raw);
    different := Print.similarity(a.raw, c.raw);
    check(is_above(same, 0.95), tprint("chromaprint: a quieter copy matches (%)", same));
    check(is_below(different, same - 0.1), tprint("chromaprint: a different tone scores lower (%)", different));
}

// soxr: a sine resampled to a new rate is the same sine, sampled there.
test_soxr :: () {
    tone: [44100] float32;
    for *tone it.* = cast(float32) (0.5 * sin(TAU64 * 1000 * it_index / 44100.0));
    out, error := Soxr.resample(tone, 44100, 48000);
    defer array_free(out);
    check(error == "" && out.count == 48000, "soxr: one second at 48 kHz");
    worst: float64;
    for i: 4800..43199 worst = Testkit.max_or_nan(worst, abs(out[i] - 0.5 * sin(TAU64 * 1000 * i / 48000.0)));
    check(is_below(worst, 1.0e-4), "soxr: the analytic sine at the new rate");
}

// ebur128: EBU Tech 3341's first two cases, a 1 kHz stereo sine at -23 and -33 dBFS.
test_ebur128 :: () {
    measure :: (dbfs: float64) -> float64 {
        samples := NewArray(48000 * 10 * 2, float32,, temp);
        amplitude := pow(10.0, dbfs / 20);
        for *samples it.* = cast(float32) (amplitude * sin(TAU64 * 1000 * (it_index / 2) / 48000.0));
        summary, error := Loudness.measure_loudness(samples, channels = 2, sample_rate = 48000);
        check(error.kind == .NONE, "ebur128: measure");
        return summary.integrated;
    }
    check(is_below(abs(measure(-23) - -23), 0.1), "ebur128: EBU Tech 3341 case 1 is -23 LUFS");
    check(is_below(abs(measure(-33) - -33), 0.1), "ebur128: 10 dB quieter is -33 LUFS");
}

// zstd: a frame made by the zstd program (printf 'Hello, zstd!' > f && zstd -19 --check f).
test_zstd :: () {
    frame := u8.[0x28,0xb5,0x2f,0xfd,0x24,0x0c,0x61,0x00,0x00,0x48,0x65,0x6c,0x6c,0x6f,0x2c,0x20,0x7a,0x73,0x74,0x64,0x21,0x6d,0xd9,0x67,0x0a];
    text, error := Zstd.decompress(frame);
    defer array_free(text);
    check(error.kind == .NONE && cast(string) text == "Hello, zstd!", "zstd: decompresses a frame from the zstd program");
    check(Zstd.frame_header(frame).content_size == 12, "zstd: reads its header");
}

// box2d: one second of free fall, against the semi-implicit Euler result for 60 steps of 4 substeps.
test_box2d :: () {
    world, error := Box2d.create_world(.{gravity = .{0, -10}});
    defer Box2d.close(*world);
    check(error == "", "box2d: create a world");
    body := Box2d.create_body(world, .{type = .DYNAMIC, position = .{0, 100}});
    Box2d.create_shape(body, Box2d.B2_Circle.{radius = 0.5});
    for 1..60 Box2d.step(world, 1.0 / 60, 4);
    // 100 - g/2 - g*h/2 with h = 1/240
    check(is_below(abs(Box2d.position(body).y - 94.97917), 0.001), "box2d: free fall after one second");
}

// tree-sitter: a query finds the two parameters of a C function.
test_tree_sitter :: () {
    using Tree_Sitter;
    tree, error := parse(language(.C), "int add(int a, int b) { return a + b; }");
    defer close(*tree);
    query, qe := compile_query(language(.C), "(parameter_declaration declarator: (identifier) @p)");
    defer close(*query);
    names: [..] string; defer array_free(names);
    for captures(*query, root_node(*tree)) array_add(*names, text(it.node));
    check(error.kind == .NONE && qe.kind == .NONE && names.count == 2 && names[0] == "a" && names[1] == "b", "tree-sitter: parameters a and b");
}

// sodium: RFC 8032's Ed25519 test 1, an empty message signed with a known seed.
test_sodium :: () {
    seed, _ := Sodium.decode_hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",, temp);
    fixed: [32] u8;
    check(seed.count == 32, "sodium: decode the RFC 8032 seed");
    memcpy(fixed.data, seed.data, 32);
    pair := Sodium.key_pair_from_seed(Sodium.Ed25519_Key_Pair, fixed);
    check(Sodium.encode_hex(Sodium.sign("", pair.secret_key)) == "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b", "sodium: RFC 8032 test 1");
}

// dear-imgui: a window with a text in libs/font's Noto Sans, drawn into pixels. Its archive has a copy of stb_truetype, as others here may.
test_dear_imgui :: () {
    check(Ui.imgui_version() == "1.93.1", "dear-imgui: version");
    ui := Ui.create_imgui();
    defer Ui.close(*ui);
    _, error := Ui.add_font(*ui, Font.FONT_NOTO_SANS_DATA, 20);
    check(!error, "dear-imgui: add a font");
    canvas := Ui_Software.make_canvas(200, 100);
    defer Ui_Software.free_canvas(*canvas);
    for 1..2 {
        Ui.begin_frame(*ui, 200, 100);
        Ui.set_next_window_position(.{});
        Ui.window("Integration", #code { Ui.text("Grüße %", 42); });
        Ui_Software.clear_canvas(*canvas, .{ 0, 0, 1, 1 });
        Ui_Software.draw_frame(*canvas, Ui.end_frame(*ui));
    }
    white, blue := 0, 0;
    for canvas.pixels { if it == 0xFFFF_FFFF white += 1; if it == 0xFFFF_0000 blue += 1; }
    check(white > 50 && blue > 1000 && blue < 19_000, "dear-imgui: a window with text on a blue ground");
}

// taglib: a C++ exception thrown and caught inside the archive, beside every other C++ runtime here, and a title
// written into a WAV in memory and read back from its bytes.
test_taglib :: () {
    check(TagC.taglib_shim_runtime_check() == 1, "taglib: C++ exception inside the archive");
    wav: [44 + 4000] u8;   // half a second of 8 kHz 8-bit mono
    header :: u8.[0x52,0x49,0x46,0x46, 0xC4,0x0F,0,0, 0x57,0x41,0x56,0x45, 0x66,0x6D,0x74,0x20, 16,0,0,0, 1,0, 1,0,
                  0x40,0x1F,0,0, 0x40,0x1F,0,0, 1,0, 8,0, 0x64,0x61,0x74,0x61, 0xA0,0x0F,0,0];
    memcpy(wav.data, header.data, header.count);
    file, error := Tags.open_tag_memory(wav);
    defer Tags.close(*file);
    check(error.kind == .NONE, "taglib: open a WAV in memory");
    check(Tags.set_title(*file, "Café ☃").kind == .NONE && Tags.save(*file).kind == .NONE, "taglib: set a title and save");
    saved, bytes_error := Tags.bytes(file,, temp);
    again, again_error := Tags.open_tag_memory(saved);
    defer Tags.close(*again);
    t, tags_error := Tags.tags(again,, temp);
    check(bytes_error.kind == .NONE && again_error.kind == .NONE && tags_error.kind == .NONE && t.title == "Café ☃", "taglib: the title survives a round trip");
    check(Tags.audio_properties(again).length_ms == 500, "taglib: half a second of audio");
}

// git2: object IDs that git itself gives, with no repository and no network.
test_git2 :: () {
    hello, error := Git2.hash_object("hello\n");
    check(error.code == .OK && Git2.to_hex(hello) == "ce013625030ba8dba906f756967f9e9ca394464a", "git2: hash-object of hello");
    tree, e2 := Git2.hash_object("", .TREE);
    check(e2.code == .OK && Git2.to_hex(tree) == "4b825dc642cb6eb9a060e54bf8d69288fbee4904", "git2: the empty tree");
    #if OS == .LINUX check(Git2.git2_https_backend() == "mbedtls", "git2: HTTPS through its own mbedTLS");
}

// onnxruntime: Y = X W + b in a 196-byte model, beside sherpa-onnx's own private ONNX Runtime. By hand, with
// W = [[0.5, -1], [2, 0.25], [-0.75, 1.5]] and b = [0.1, -0.2], X's rows [1,2,3] and [0,1,0] give [2.35, 3.8] and [2.1, 0.05].
test_onnxruntime :: () {
    session, error := Ort.open_session(ORT_LINEAR);
    defer Ort.close(*session);
    check(!error.kind, "onnxruntime: open the model");
    x := float32.[1,2,3, 0,1,0];
    input:, error = Ort.make_tensor(x, .[2, 3]);
    defer Ort.close(*input);
    outputs:, error = Ort.run(session, .[.{"X", input}]);
    defer Ort.close(*outputs);
    check(!error.kind && outputs.count == 1, "onnxruntime: run");
    if error.kind || !outputs.count return;
    y:, error = Ort.tensor_data(outputs[0], float32);
    check(!error.kind && y.count == 4 && is_below(abs(y[0] - 2.35), 1.0e-5) && is_below(abs(y[1] - 3.8), 1.0e-5) && is_below(abs(y[2] - 2.1), 1.0e-5) && is_below(abs(y[3] - 0.05), 1.0e-5), "onnxruntime: Y = X W + b");
}

ORT_LINEAR :: u8.[
    0x08, 0x08, 0x12, 0x0e, 0x6a, 0x61, 0x69, 0x2d, 0x6c, 0x69, 0x62, 0x73, 0x20, 0x74, 0x65, 0x73, 0x74, 0x73, 0x3a, 0xa9, 0x01, 0x0a, 0x19, 0x0a,
    0x01, 0x58, 0x0a, 0x01, 0x57, 0x12, 0x02, 0x58, 0x57, 0x1a, 0x05, 0x6e, 0x6f, 0x64, 0x65, 0x30, 0x22, 0x06, 0x4d, 0x61, 0x74, 0x4d, 0x75, 0x6c,
    0x0a, 0x16, 0x0a, 0x02, 0x58, 0x57, 0x0a, 0x01, 0x62, 0x12, 0x01, 0x59, 0x1a, 0x05, 0x6e, 0x6f, 0x64, 0x65, 0x31, 0x22, 0x03, 0x41, 0x64, 0x64,
    0x12, 0x04, 0x74, 0x65, 0x73, 0x74, 0x2a, 0x27, 0x08, 0x03, 0x08, 0x02, 0x10, 0x01, 0x25, 0x00, 0x00, 0x00, 0x3f, 0x25, 0x00, 0x00, 0x80, 0xbf,
    0x25, 0x00, 0x00, 0x00, 0x40, 0x25, 0x00, 0x00, 0x80, 0x3e, 0x25, 0x00, 0x00, 0x40, 0xbf, 0x25, 0x00, 0x00, 0xc0, 0x3f, 0x42, 0x01, 0x57, 0x2a,
    0x11, 0x08, 0x02, 0x10, 0x01, 0x25, 0xcd, 0xcc, 0xcc, 0x3d, 0x25, 0xcd, 0xcc, 0x4c, 0xbe, 0x42, 0x01, 0x62, 0x5a, 0x18, 0x0a, 0x01, 0x58, 0x12,
    0x13, 0x0a, 0x11, 0x08, 0x01, 0x12, 0x0d, 0x0a, 0x07, 0x12, 0x05, 0x62, 0x61, 0x74, 0x63, 0x68, 0x0a, 0x02, 0x08, 0x03, 0x62, 0x18, 0x0a, 0x01,
    0x59, 0x12, 0x13, 0x0a, 0x11, 0x08, 0x01, 0x12, 0x0d, 0x0a, 0x07, 0x12, 0x05, 0x62, 0x61, 0x74, 0x63, 0x68, 0x0a, 0x02, 0x08, 0x02, 0x42, 0x04,
    0x0a, 0x00, 0x10, 0x11,
];

// Faust's one second of a 440 Hz oscillator at 48 kHz, kept from test_faust for the libraries after it.
faust_tone: [] float32;

// A file of the repository, read while compiling, so the program needs no files beside it.
embed :: (relative: string) -> string {
    data, ok := read_entire_file(tprint("%1%2", #filepath, relative));
    assert(ok, "can't read % to embed it", relative);
    return data;
}

// miniaudio and realtime: miniaudio's null backend, which keeps a real device's time with no sound card, plays what
// this thread feeds it through a realtime ring buffer. Every value must reach the audio thread once, in order.
Playback :: struct {
    ring: Realtime.Spsc_Ring(float);
    next: s64;          // the value the audio thread expects next
    consumed: s64;
    out_of_order: s64;
}

play_from_ring :: (p: *Playback, output: [] float, input: [] float, frames: int) {
    for * output {
        it.* = 0;
        value, ok := Realtime.pop(*p.ring);
        if !ok continue;
        if value != cast(float) p.next p.out_of_order += 1;
        p.next += 1;
        p.consumed += 1;
    }
}

test_miniaudio :: () {
    print("      %\n", Audio.miniaudio_version());
    audio, error := Audio.open_miniaudio(.NULL);
    defer Audio.close(*audio);
    check(error.kind == .NONE, "miniaudio: the null backend opens");
    p: Playback;
    check(Realtime.init(*p.ring, 4096), "realtime: a ring of 4096");
    defer Realtime.close(*p.ring);
    device, device_error := Audio.open_device(*audio, .{kind = .PLAYBACK, sample_rate = 48000, playback_channels = 1, period_frames = 480, periods = 2}, *p, play_from_ring);
    defer Audio.close(*device);
    check(device_error.kind == .NONE && device.backend == .NULL && device.playback_name == "NULL Playback Device" && device.sample_rate == 48000,
          tprint("miniaudio: a null playback device at 48 kHz (%)", device.playback_name));
    if device_error.kind != .NONE return;

    written: s64;
    chunk: [512] float;
    check(Audio.start(*device).kind == .NONE, "miniaudio: start");
    start_time := seconds_since_init();
    while seconds_since_init() - start_time < 0.4 {
        space := min(Realtime.write_space(*p.ring), chunk.count);
        for 0..space - 1 chunk[it] = cast(float) (written + it);
        written += Realtime.write(*p.ring, array_view(chunk, 0, space));
        sleep_milliseconds(2);
    }
    check(Audio.stop(*device).kind == .NONE, "miniaudio: stop");
    // At 48 kHz, 0.4 s is 19200 frames; well over 0.1 s of them must have been played, however the machine stalls.
    check(p.consumed >= 4800, tprint("miniaudio: the audio thread played % frames in 0.4 s", p.consumed));
    check(p.out_of_order == 0 && p.consumed == written - Realtime.read_available(*p.ring),
          tprint("realtime: every value crossed to miniaudio's thread once, in order (% written, % played, % left)", written, p.consumed, Realtime.read_available(*p.ring)));

    // miniaudio decodes the 16-bit WAV that sherpa-onnx writes: its s16 to float is x / 32768.
    N :: 1600;
    tone: [N] float32;
    for * tone it.* = cast(float32) (0.5 * sin(TAU64 * 440.0 * it_index / 16000.0));
    wav, wav_error := Sherpa.write_wave_to_memory(tone, 16000,, temp);
    decoded, decode_error := Audio.decode_audio(wav);
    defer Audio.free_decoded_audio(*decoded);
    check(!wav_error && decode_error.kind == .NONE && decoded.frames == N && decoded.channels == 1 && decoded.sample_rate == 16000, "miniaudio: decodes sherpa-onnx's WAV");
    worst: float64;
    for decoded.samples worst = Testkit.max_or_nan(worst, abs(it - tone[it_index]));
    check(decoded.samples.count == N && is_below(worst, 2.0 / 32768), tprint("miniaudio: within 16-bit rounding of the sine (% LSB)", worst * 32768));
}

// kbtextshape: what HarfBuzz 15.0.0 gives for the same text and font (bindings/kbtextshape/tests/golden.jai). Then the
// font library's own shaper and kbtextshape, two independent readers, shape the font library's built-in Noto Sans alike.
KB_LATIN :: #run embed("../../bindings/kbtextshape/tests/fonts/latin.ttf");

test_kbtextshape :: () {
    shaper: Shape.Shaper;
    defer Shape.close(*shaper);
    _, error := Shape.add_font(*shaper, cast([] u8) KB_LATIN);
    check(error == "", "kbtextshape: open Noto Sans's Latin subset");
    {
        shaped, shape_error := Shape.shape(*shaper, "office");
        defer Shape.free_shaped_text(*shaped);
        ids :: u16.[80, 123, 68, 70];       // o, the ffi ligature, c, e
        clusters :: s32.[0, 1, 4, 5];
        advances :: s32.[605, 946, 480, 564];
        same := shape_error == "" && shaped.glyphs.count == ids.count;
        if same for shaped.glyphs if it.id != ids[it_index] || it.cluster != clusters[it_index] || it.x_advance != advances[it_index] same = false;
        check(same, "kbtextshape: \"office\" as HarfBuzz shapes it, with the ffi ligature");
    }
    {
        TEXT :: "AVATAR Type WAVE To.";
        shaped, shape_error := Shape.shape(*shaper, TEXT);
        defer Shape.free_shaped_text(*shaped);
        advances :: s32.[599, 560, 569, 486, 639, 622, 260, 536, 510, 615, 564, 260, 890, 599, 600, 556, 260, 486, 605, 268];
        same := shape_error == "" && shaped.glyphs.count == advances.count;
        if same for shaped.glyphs if it.x_advance != advances[it_index] same = false;
        check(same, "kbtextshape: kerning as HarfBuzz gives it");
    }

    face := Font.font_noto_sans();
    // fontTools' numbers for the file (libs/font/tests/data/expected.jai).
    check(face.glyph_count == 531 && face.units_per_em == 1000 && face.cap_height == 714, "font: the built-in Noto Sans has 531 glyphs, 1000 units per em, cap height 714");
    noto: Shape.Shaper;
    defer Shape.close(*noto);
    _, noto_error := Shape.add_font(*noto, cast([] u8) Font.FONT_NOTO_SANS_DATA);
    TEXT :: "AVATAR Type WAVE To.";
    theirs, theirs_error := Shape.shape(*noto, TEXT);
    defer Shape.free_shaped_text(*theirs);
    ours := Font.shape_simple(*face, TEXT);
    defer array_free(ours);
    same := noto_error == "" && theirs_error == "" && ours.count == theirs.glyphs.count && ours.count == TEXT.count;
    if same for ours if it.glyph != theirs.glyphs[it_index].id || it.x_advance != theirs.glyphs[it_index].x_advance same = false;
    check(same, "font: the same glyphs and kerned advances from the built-in font as kbtextshape gives");
    bitmap, render_error := Font.render_glyph(*face, Font.glyph_index(*face, #char "g"), 24);
    defer Font.free_bitmap(*bitmap);
    ink := 0;
    for bitmap.pixels if it > 128 ink += 1;
    check(render_error.kind == .NONE && bitmap.width > 5 && bitmap.height > 10 && ink > 10, "font: renders a glyph at 24 px");
}

// opus: its lookahead, the decoder's measured delay, and an Ogg Opus file of Faust's tone that FFmpeg's independent
// demuxer and decoder read back to the sample.
test_opus :: () {
    print("      %\n", Opus.opus_version());
    check(begins_with(Opus.opus_version(), "libopus 1.6.1"), "opus: libopus 1.6.1");
    RATE :: 48000;
    FRAME :: 960;
    encoder, error := Opus.open_opus_encoder(RATE, channels = 1, options = .{bitrate = 64000});
    defer Opus.close(*encoder);
    decoder, decoder_error := Opus.open_opus_decoder(RATE, channels = 1);
    defer Opus.close(*decoder);
    check(!error.kind && !decoder_error.kind, "opus: encoder and decoder");
    // 2.5 ms of overlap plus 4 ms, at 48 kHz.
    check(Opus.lookahead(encoder) == 312, "opus: lookahead is 312 samples");

    // Noise below about 3 kHz (a running average of white noise), whose delay correlation finds without ambiguity.
    COUNT :: RATE / 2;
    input := NewArray(COUNT, float32,, temp);
    state: u32 = 12345;
    sum: float32;
    history: [12] float32;
    for * input {
        state = state * 1664525 + 1013904223;
        white := (cast(float32) (state >> 8) / (1 << 24)) * 2 - 1;
        sum += white - history[it_index % 12];
        history[it_index % 12] = white;
        it.* = sum / 12 * 0.8;
    }
    decoded: [..] float32;
    decoded.allocator = temp;
    for frame: 0..COUNT / FRAME - 1 {
        packet, encode_error := Opus.encode(*encoder, array_view(input, frame * FRAME, FRAME),, temp);
        out: [FRAME] float32;
        n := Opus.decode(*decoder, packet, out);
        if encode_error.kind || n != FRAME { check(false, "opus: encode and decode a frame"); return; }
        array_add(*decoded, ..out);
    }
    delay := Testkit.signal_delay(array_view(input, 4800, 9600), array_view(decoded, 4800, 9600 + 600), 600);
    check(delay.samples == 312 && is_above(delay.correlation, 0.9), tprint("testkit: the decoder lags by the lookahead (% samples, correlation %)", delay.samples, delay.correlation));

    if !faust_tone.count { check(false, "opus: no tone from Faust"); return; }
    path := tprint("%.tone.opus", HERE);
    defer file_delete(path);
    write_error := Opus.write_ogg_opus(path, faust_tone, RATE, 1, .{comments = .["TITLE=Faust"]});
    check(!write_error.kind, "opus: wrote Faust's tone as Ogg Opus");
    media, open_error := open_media(path);
    check(open_error.code == 0 && media.container_name == "ogg" && media.streams.count == 1 && media.streams[0].codec_name == "opus", "ffmpeg: opened it as Ogg Opus");
    defer close(*media);
    heard: [..] float32;
    heard.allocator = temp;
    for frame: audio_frames(*media) {
        if frame.sample_format == .FLTP array_add(*heard, ..audio_samples(frame, float32, 0));
        else if frame.sample_format == .FLT array_add(*heard, ..audio_samples(frame, float32));
    }
    // RFC 7845: pre-skip and the last granule position give back exactly the samples written.
    check(heard.count == RATE, tprint("ffmpeg: decoded % samples, as written %", heard.count, RATE));
    // Pre-skip took out the encoder's delay exactly. The tone repeats every 109 samples, so look within 40 either way.
    if heard.count == RATE {
        lag := Testkit.signal_delay(array_view(faust_tone, 4800, 24000), array_view(heard, 4800, 24000), 40);
        check(lag.samples == 0 && is_above(lag.correlation, 0.99), tprint("testkit: no lag between Faust's tone and FFmpeg's decoding (% samples, correlation %)", lag.samples, lag.correlation));
    }
    frequency, amplitude := Testkit.signal_dominant_frequency(heard, RATE);
    check(is_below(abs(frequency - 440), 0.5) && is_above(amplitude, 0.9) && is_below(amplitude, 1.1), tprint("testkit: FFmpeg's decoding is 440 Hz at about 1 (% Hz, %)", frequency, amplitude));
}

// rnnoise: the built-in model is upstream's (size and FNV-1a of dump_weights_blob's output, tests/golden), and it
// treats Faust's steady tone as noise.
test_rnnoise :: () {
    blob := Denoise.rnnoise_default_model_blob();
    defer array_free(blob);
    h: u64 = 0xcbf29ce484222325;
    for blob { h ^= it; h *= 0x100000001b3; }
    check(blob.count == 1401600 && h == 0x42240c2df35c4705, "rnnoise: the built-in model is upstream's, byte for byte");
    if !faust_tone.count { check(false, "rnnoise: no tone from Faust"); return; }

    // The tone at 10 dB SNR in uniform noise, as rnnoise's own tests do with steady tones.
    tone_power: float64;
    for faust_tone tone_power += it * it;
    tone_power /= faust_tone.count;
    level := cast(float32) sqrt(tone_power / 10 * 3);
    noisy := NewArray(faust_tone.count, float32,, temp);
    state: u32 = 7;
    for faust_tone {
        state = state * 1664525 + 1013904223;
        noisy[it_index] = it * 0.5 + level * 0.5 * ((cast(float32) (state >> 8) / (1 << 24)) * 2 - 1);
    }
    out, error := Denoise.rnnoise(noisy,, temp);
    check(error == "" && out.count == noisy.count, "rnnoise: denoised");
    power :: (x: [] float32) -> float64 {
        sum: float64;
        for i: x.count / 2..x.count - 1 sum += x[i] * x[i];
        return sum / (x.count - x.count / 2);
    }
    drop := 10 * log(power(noisy) / power(out)) / log(10.0);
    check(is_at_least(drop, 25), tprint("rnnoise: a steady tone in noise comes out at least 25 dB down (% dB)", drop));
}

// ggml: a matrix product worked out by hand, on the CPU backend that whisper and llama share.
test_ggml :: () {
    print("      ggml % on the % CPU variant\n", Ggml.ggml_version(), Ggml.ggml_cpu_variant());
    check(Ggml.ggml_version() == "1.0.0", "ggml: 1.0.0");
    backend, error := Ggml.open_backend();
    defer Ggml.close(*backend);
    check(!error, "ggml: a CPU backend");
    if error return;
    // c = a × bᵀ for a = [[1 2 3] [4 5 6]] and b = [[7 8 9] [10 11 12]]: [[50 68] [122 167]], stored as 50, 122, 68, 167.
    a := float32.[1, 2, 3,   4, 5, 6];
    b := float32.[7, 8, 9,   10, 11, 12];
    params := GgmlC.ggml_init_params.{mem_size = 8 * GgmlC.ggml_tensor_overhead() + GgmlC.ggml_graph_overhead(), no_alloc = true};
    ctx := GgmlC.ggml_init(params);
    defer GgmlC.ggml_free(ctx);
    ta := GgmlC.ggml_new_tensor_2d(ctx, .F32, 3, 2);
    tb := GgmlC.ggml_new_tensor_2d(ctx, .F32, 3, 2);
    tc := GgmlC.ggml_mul_mat(ctx, ta, tb);
    graph := GgmlC.ggml_new_graph(ctx);
    GgmlC.ggml_build_forward_expand(graph, tc);
    buffer := GgmlC.ggml_backend_alloc_ctx_tensors(ctx, backend.handle);
    defer GgmlC.ggml_backend_buffer_free(buffer);
    GgmlC.ggml_backend_tensor_set(ta, a.data, 0, size_of(type_of(a)));
    GgmlC.ggml_backend_tensor_set(tb, b.data, 0, size_of(type_of(b)));
    computed := GgmlC.ggml_backend_graph_compute(backend.handle, graph) == .SUCCESS;
    c: [4] float32;
    GgmlC.ggml_backend_tensor_get(tc, c.data, 0, size_of(type_of(c)));
    check(computed && c[0] == 50 && c[1] == 122 && c[2] == 68 && c[3] == 167, tprint("ggml: a × bᵀ = %", c));
}

// The messages whisper.cpp and llama.cpp log reach ggml's one log hook, set through the ggml binding.
Log_Count :: struct { whisper: s64; llama: s64; }
log_count: Log_Count;

count_log :: (message: string, data: *void, info: Log_Info) {
    if contains(message, "whisper") atomic_add(*log_count.whisper, 1);
    if contains(message, "llama") atomic_add(*log_count.llama, 1);
}

model_folder :: (variable: string, name: string) -> string {
    folder := environment_variable(variable);
    if !folder folder = tprint("%bindings/%/models", REPO, name);
    return folder;
}

// whisper: without a model, its language table; with ggml-tiny.en.bin, JFK's inaugural address read by miniaudio,
// transcribed as upstream's whisper-cli does (bindings/whisper/tests/golden.jai).
test_whisper :: () {
    print("      whisper.cpp %\n", Whisper.whisper_version());
    check(Whisper.whisper_version() == "1.9.6", "whisper: 1.9.6");
    de := Whisper.whisper_language_id("de");
    check(de == 2 && Whisper.whisper_language_name(de) == "german" && Whisper.whisper_language_code(0) == "en", "whisper: its language table (en 0, de 2)");

    folder := model_folder("WHISPER_MODELS", "whisper");
    model := tprint("%/ggml-tiny.en.bin", folder);
    wav := tprint("%/jfk.wav", folder);
    if !file_exists(model) || !file_exists(wav) { skip(tprint("whisper: no model in %", folder)); return; }
    speech, decode_error := Audio.decode_audio_file(wav, channels = 1, sample_rate = 16000);
    defer Audio.free_decoded_audio(*speech);
    check(decode_error.kind == .NONE && speech.frames == 176000, "miniaudio: read jfk.wav, 11 s at 16 kHz");

    log_count = .{};
    counting := context;
    counting.logger = count_log;
    push_context counting { Ggml.use_ggml_context_logger(.INFO); }
    w, error := Whisper.open_whisper(model);
    Ggml.set_ggml_log_level(.ERROR);
    defer Whisper.close(*w);
    check(error.kind == .NONE, "whisper: open ggml-tiny.en.bin");
    check(log_count.whisper > 0, tprint("ggml: whisper.cpp's messages reach the ggml binding's logger (%)", log_count.whisper));
    if error.kind != .NONE return;
    transcript, transcribe_error := Whisper.transcribe(*w, speech.samples, .{threads = 4});
    defer Whisper.free_transcript(*transcript);
    GREEDY :: string.[" And so my fellow Americans ask not what your country can do for you", " ask what you can do for your country."];
    same := transcribe_error.kind == .NONE && transcript.segments.count == GREEDY.count;
    if same for transcript.segments if it.text != GREEDY[it_index] same = false;
    check(same && transcript.segments[0].end_ms == 8000, "whisper: \"ask not what your country can do for you\", as whisper-cli hears it");
}

// llama: without a model, a chat template; with stories15M-q4_0.gguf, the 64 tokens upstream's llama-simple
// generates greedily (bindings/llama/tests/golden.jai).
test_llama :: () {
    print("      llama.cpp %\n", Llama.llama_version());
    check(Llama.llama_version() == "1.0.0", "llama: 1.0.0");
    conversation := Llama.Llama_Chat_Message.[.{"system", "Be brief."}, .{"user", "Hi"}];
    text, error := Llama.apply_chat_template("chatml", conversation,, temp);
    check(error.kind == .NONE && text == "<|im_start|>system\nBe brief.<|im_end|>\n<|im_start|>user\nHi<|im_end|>\n<|im_start|>assistant\n", "llama: the ChatML template");

    folder := model_folder("LLAMA_MODELS", "llama");
    path := tprint("%/stories15M-q4_0.gguf", folder);
    if !file_exists(path) { skip(tprint("llama: no model in %", folder)); return; }
    log_count = .{};
    counting := context;
    counting.logger = count_log;
    push_context counting { Ggml.use_ggml_context_logger(.INFO); }
    model, model_error := Llama.open_llama_model(path);
    Ggml.set_ggml_log_level(.ERROR);
    defer Llama.close(*model);
    check(model_error.kind == .NONE && model.vocabulary_size == 32000, "llama: open stories15M-q4_0.gguf");
    check(log_count.llama > 0, tprint("ggml: llama.cpp's messages reach the ggml binding's logger (%)", log_count.llama));
    if model_error.kind != .NONE return;
    ctx, ctx_error := Llama.open_llama_context(*model, .{context_size = 512});
    defer Llama.close(*ctx);
    sampler := Llama.make_sampler(.{temperature = 0});
    defer Llama.close(*sampler);
    result, generate_error := Llama.generate(*ctx, *sampler, "Once upon a time, there was a little girl named Lily.", .{max_tokens = 64});
    defer Llama.free_generation(*result);
    GREEDY :: " She loved to play outside and explore the world around her. One day, she went on a walk in the forest and saw a big, scary bear. She was scared and didn't know what to do.\nSuddenly, she heard a voice behind her. It was her mom! \"";
    check(ctx_error.kind == .NONE && generate_error.kind == .NONE && result.prompt_tokens == 15 && result.tokens.count == 64 && result.text == GREEDY,
          "llama: 64 tokens as llama-simple generates them");
}

// audio-plugin's core, with no format adapter: a plugin's parameter changes mid-block, at its sample, and its state
// is the documented bytes.
Drive_Plugin :: struct {
    INFO :: Plugin.Plugin_Info.{id = "org.jai-libs.integration.drive", name = "Drive", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};

    drive: float = 0.25;    @Param(min=0,max=2)

    process :: (using d: *Drive_Plugin, block: *Plugin.Process_Block) {
        for i: 0..block.frames - 1  block.outputs[0][i] = block.inputs[0][i] * drive;
    }
}

test_audio_plugin :: () {
    class := Plugin.make_plugin_class(Drive_Plugin);
    instance := Plugin.create_instance(*class);
    defer Plugin.destroy_instance(instance);
    Plugin.activate(instance, 48000, 64);
    input, output: [64] float;
    for * input it.* = 1;
    ins := *float.[input.data];
    outs := *float.[output.data];
    Plugin.with_audio_context(instance, #code {
        runner := Plugin.begin_block(instance, 64, ins, outs);
        e := Plugin.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1.5};
        Plugin.advance(*runner, 16);
        Plugin.deliver(*runner, *e);
        Plugin.finish_block(*runner);
    });
    check(output[0] == 0.25 && output[15] == 0.25 && output[16] == 1.5 && output[63] == 1.5, "audio-plugin: a parameter changes at its sample");
    bytes: [..] u8;
    defer array_free(bytes);
    Plugin.save_state(instance, *bytes);
    // "JAPS", format 1, state version 1, one parameter; then its id, FNV-1a of "drive", and 1.5 as a little-endian double.
    EXPECTED :: u8.[0x4A, 0x41, 0x50, 0x53, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0x77, 0xE6, 0xAE, 0x1F, 0, 0, 0, 0, 0, 0, 0xF8, 0x3F];
    same := bytes.count == EXPECTED.count;
    if same for EXPECTED if bytes[it_index] != it same = false;
    check(same, "audio-plugin: the state is the documented bytes");
}

// dsp: Faust's 440 Hz oscillator, one second long, is one bin of a real FFT, with half the length as its magnitude.
test_dsp :: () {
    print("      dsp %\n", Dsp.dsp_version());
    check(is_below(abs(Dsp.db_to_amplitude(-20.0) - 0.1), 1.0e-12), "dsp: -20 dB is 0.1");
    if !faust_tone.count { check(false, "dsp: no tone from Faust"); return; }
    spectrum := Dsp.rfft(faust_tone);
    defer array_free(spectrum);
    peak := 0;
    for spectrum if Dsp.abs(it) > Dsp.abs(spectrum[peak]) peak = it_index;
    magnitude := Dsp.abs(spectrum[440]) / (faust_tone.count / 2);
    check(spectrum.count == 24001 && peak == 440 && is_below(abs(magnitude - 1), 0.01), tprint("dsp: the spectrum peaks at 440 Hz with magnitude 1 (bin %, %)", peak, magnitude));
    frequency, amplitude := Testkit.signal_dominant_frequency(faust_tone, 48000);
    check(is_below(abs(frequency - 440), 0.05) && is_below(abs(amplitude - 1), 0.01), tprint("testkit: the same tone measures 440 Hz at 1 (% Hz, %)", frequency, amplitude));
}

// uniform: a date's groups, rearranged, and a pattern it refuses.
test_uniform :: () {
    re, error := Uniform.compile_regex("(?P<year>\\d{4})-(\\d\\d)-(\\d\\d)");
    defer Uniform.close(*re);
    text := Uniform.replace_all(*re, "2026-12-11 or 2027-01-02", "$3/$2/$year");
    defer free(text);
    check(error.kind == .NONE && text == "11/12/2026 or 02/01/2027", "uniform: dates rearranged");
    _, error = Uniform.compile_regex("(a");
    check(error.kind == .SYNTAX, "uniform: a missing ) is an error");
}

// midi: a Standard MIDI File written and read back, with the header bytes the specification gives, and the tempo map.
test_midi :: () {
    check(Midi.note_to_frequency(69) == 440 && Midi.note_to_frequency(81) == 880 && Midi.note_name(61) == "C#4", "midi: A4 is 440 Hz, A5 880, key 61 is C#4");
    smf := Midi.make_smf(.FORMAT_1, 480);
    defer Midi.free_smf(*smf);
    Midi.add(Midi.add_track(*smf), Midi.smf_tempo_event(0, Midi.smf_tempo_from_bpm(120)));
    notes := Midi.add_track(*smf);
    KEYS :: int.[69, 72, 76];
    for KEYS Midi.add_note(notes, it_index * 480, 480, 0, it, 100);
    bytes, error := Midi.write_smf(smf);
    defer array_free(bytes);
    HEADER :: u8.[0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0, 2, 0x01, 0xE0];  // MThd, length 6, format 1, 2 tracks, 480
    same := error.kind == .NONE && bytes.count > HEADER.count;
    if same for HEADER if bytes[it_index] != it same = false;
    check(same, "midi: the header chunk as the SMF specification lays it out");

    back, read_error := Midi.read_smf(bytes);
    defer Midi.free_smf(*back);
    merged := Midi.merge_tracks(back);
    defer array_free(merged);
    map := Midi.make_tempo_map(back);
    defer Midi.free_tempo_map(*map);
    found: [..] int;
    found.allocator = temp;
    for merged if it.kind == .MIDI && Midi.is_note_on(it.message) {
        if it.tick != found.count * 480 || !is_at_most(abs(Midi.ticks_to_seconds(map, cast(float64) it.tick) - found.count * 0.5), 1.0e-9) break;
        array_add(*found, it.message.key);
    }
    check(read_error.kind == .NONE && found.count == 3 && found[0] == 69 && found[1] == 72 && found[2] == 76, "midi: the notes read back at their ticks, half a second apart at 120 bpm");
}

// shell: text through a real child process, which is this program again (see shell_child), then through text stages. Then
// the platform's own shell, for an exit code that has to come back.
test_shell :: () {
    c := Shell.cmd(get_path_of_running_executable(), SHELL_CHILD, "a b; echo \"injected\"");
    p := Shell.to_pipeline(c);
    vowel_first :: (line: string) -> bool { return contains("AEIOU", slice(line, 0, 1)); }
    Shell.add_stage(*p, Shell.filter_lines(vowel_first));
    Shell.add_stage(*p, Shell.sort());
    Shell.add_stage(*p, Shell.uniq(count = true));
    p.stdin = Shell.from_text("pear\nelder\napple\nelder\nfig\n");
    p.timeout_ms = 60_000;
    text, error := Shell.output(p);
    defer free(text);
    check(!error && text == "1 A B; ECHO \"INJECTED\"\n1 APPLE\n2 ELDER", tprint("shell: text through a child process and three Jai stages (%)", ifx error then error else replace(text, "\n", ", ",, temp)));

    result, exit_error := Shell.run(Shell.system_shell("exit 3"));
    check(result.exit_code == 3 && contains(exit_error, "exited with code 3"), tprint("shell: the platform's shell's exit code comes back (%)", exit_error));
}

// This program as test_shell's child: its argument and then its standard input, in capitals.
SHELL_CHILD :: "--shell-child";
shell_child :: (argument: string) {
    shout :: (line: string) -> string { return to_upper_copy(line,, temp); }
    print("%\n", shout(argument));
    result, error := Shell.run(Shell.to_pipeline(Shell.map_lines(shout)));
    if error exit(1);
}

// Every library with an archive, and every one in libs/, is tested above. The rest of bindings/ is types only.
PARTS :: string.["sqlite/vector", "sherpa-onnx/vad", "sherpa-onnx/vad-last"];

test_every_library :: () {
    found := 0;
    for kind: string.["bindings", "libs"] {
        names: [..] string;
        visit_files(tprint("%1%2", REPO, kind), false, *names, (info: *File_Visit_Info, names: *[..] string) {
            if info.is_directory array_add(names, copy_string(info.short_name));
        }, visit_files = false, visit_directories = true);
        for name: names {
            manifest, ok := read_entire_file(tprint("%1%2/%3/jai-libs.toml", REPO, kind, name), log_errors = false);
            if !ok continue;
            has_archive := false;
            for split(manifest, "\n") if begins_with(it, "archive") has_archive = true;
            if kind == "bindings" && !has_archive continue;
            found += 1;
            if !array_find(covered, name) check(false, tprint("%/% isn't tested in this program: add it, with a run() in main", kind, name));
        }
    }
    for PARTS if !array_find(covered, it) check(false, tprint("% isn't tested: its run() is missing from main", it));
    check(found > 0, tprint("every library in bindings/ with an archive, and in libs/, is in this program (%)", found));
}

main :: () {
    args := get_command_line_arguments();
    if args.count == 3 && args[1] == SHELL_CHILD { shell_child(args[2]); return; }
    HERE = copy_string(path_strip_filename(get_path_of_running_executable()));
    REPO = sprint("%../../", HERE);
    run("blake3", test_blake3);
    run("sqlite", test_sqlite);
    run("sqlite/vector", test_sqlite_vectors);
    run("llvm-faust", test_llvm);
    run("sherpa-onnx", test_sherpa);
    run("sherpa-onnx/vad", test_sherpa_vad);
    run("ffmpeg", test_ffmpeg);
    run("faust", test_faust);
    run("soloud", test_soloud);
    run("chromaprint", test_chromaprint);
    run("soxr", test_soxr);
    run("ebur128", test_ebur128);
    run("zstd", test_zstd);
    run("box2d", test_box2d);
    run("tree-sitter", test_tree_sitter);
    run("sodium", test_sodium);
    run("taglib", test_taglib);
    run("dear-imgui", test_dear_imgui);
    run("git2", test_git2);
    run("onnxruntime", test_onnxruntime);
    run("miniaudio realtime", test_miniaudio);
    run("kbtextshape font", test_kbtextshape);
    run("opus testkit", test_opus);
    run("rnnoise", test_rnnoise);
    run("ggml", test_ggml);
    run("whisper", test_whisper);
    run("llama", test_llama);
    run("audio-plugin", test_audio_plugin);
    run("shell", test_shell);
    run("dsp", test_dsp);
    run("midi", test_midi);
    run("uniform", test_uniform);
    run("sherpa-onnx/vad-last", test_sherpa_vad_again);
    test_every_library();
    for skips print("skipped: %\n", it);
    if failures { print("integration test: % of % checks FAILED, % skipped\n", failures, checks, skips.count); exit(1); }
    print("integration test: % checks passed, % skipped\n", checks, skips.count);
}
