// Final integration test: every binding in one program, on one link line, working together.
// A clash between the bindings' symbols or C++ runtimes shows up here as a link failure or a crash.
//
// Run with `jaic build.jai -interp -- integration`, or by hand from the repo root:
//   jaic tests/integration/all_bindings.jai -import_dir bindings -exe tests/integration/all_bindings.bin
#import "Basic";
#import "File";
#import "Math";
#import "String";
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
#import "ffmpeg"; // imported plainly: `for frame: video_frames(*media)` needs it
#load "../../bindings/ffmpeg/examples/sample.jai";

failures := 0;

check :: (ok: bool, what: string, loc := #caller_location) {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if !ok failures += 1;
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
    check(!jit_error, "llvm: create JIT");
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
    check(!Llvm.verify_module(m), "llvm: module verifies");
    add_error := Llvm.jit_add_module(*jit, *m);
    check(!add_error, "llvm: JIT accepts module");
    fn, lookup_error := Llvm.jit_lookup(*jit, "add", Add);
    check(!lookup_error, "llvm: lookup");
    check(fn(40, 2) == 42, "llvm: JIT-compiled add(40, 2) == 42");
}

// sherpa-onnx's WAV code round-trips a known sine wave. No model is needed.
test_sherpa :: () {
    print("      sherpa-onnx % with onnxruntime %\n", Sherpa.sherpa_version(), Sherpa.sherpa_onnxruntime_version());
    N :: 1600;
    samples: [N] float32;
    for * samples it.* = cast(float32) (0.5 * sin(TAU64 * 440.0 * it_index / 16000.0));
    view: [] float32 = samples;
    encoded, encode_error := Sherpa.write_wave_to_memory(view, 16000,, temp);
    check(!encode_error, "sherpa: wave encoded");
    check(encoded.count > N, "sherpa: wave has data");
    wave, error := Sherpa.read_wave_from_memory(encoded);
    check(!error, "sherpa: wave decoded");
    defer Sherpa.close(*wave);
    check(wave.samples.count == N && wave.sample_rate == 16000, "sherpa: wave shape");
    largest: float32;
    for wave.samples largest = max(largest, abs(it - samples[it_index]));
    check(largest < 0.001, "sherpa: samples within 16-bit rounding");
}

// FFmpeg encodes a clip and decodes it again. The decoded pixels and file are hashed by BLAKE3 and logged in SQLite.
test_ffmpeg :: () {
    set_ffmpeg_log_level(.ERROR);
    path := "tests/integration/.clip.mp4";
    write_error := write_sample_clip(path);
    check(write_error.code == 0, "ffmpeg: encoded a clip");
    defer file_delete(path);
    media, open_error := open_media(path);
    check(open_error.code == 0, "ffmpeg: reopened the clip");
    defer close(*media);
    count := 0;
    h: Blake3.Hasher;
    Blake3.init(*h);
    for frame: video_frames(*media) {
        plane := plane_row(video_plane(frame, 0), 0);
        Blake3.update(*h, plane);
        count += 1;
    }
    check(count == 50, tprint("ffmpeg: decoded % video frames, expected 2 s at 25 fps", count));

    db := Sqlite.open_sqlite(":memory:");
    defer Sqlite.close(*db);
    Sqlite.exec(db, "create table clips(frames int, digest text)");
    Sqlite.exec(db, "insert into clips values (?, ?)", count, Blake3.to_hex(Blake3.finalize(*h)));
    q := Sqlite.prepare(db, "select frames, length(digest) from clips");
    defer Sqlite.close(*q);
    has_row := Sqlite.step(q);
    check(has_row && Sqlite.column(q, 0, int) == count && Sqlite.column(q, 1, int) == 64, "ffmpeg: results stored in sqlite");
}

// Faust compiles DSP through its own LLVM, with its embedded standard library, in the same process as the JIT above.
// Its output then travels: Faust -> sherpa-onnx writes a WAV -> FFmpeg decodes it -> BLAKE3 hashes the samples.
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
    peak: float32;
    crossings := 0;
    for samples {
        peak = max(peak, abs(it));
        if it_index && (samples[it_index - 1] < 0) != (it < 0) crossings += 1;
    }
    check(peak > 0.99 && peak <= 1.001, "faust: oscillator peak near 1");
    check(abs(crossings - 880) <= 2, tprint("faust: one second at 440 Hz has about 880 zero crossings (%)", crossings));

    path := "tests/integration/.tone.wav";
    check(!Sherpa.write_wave(path, samples, RATE), "sherpa: wrote Faust's output as WAV");
    defer file_delete(path);
    set_ffmpeg_log_level(.ERROR);
    media, open_error := open_media(path);
    check(open_error.code == 0, "ffmpeg: opened that WAV");
    defer close(*media);
    decoded := 0;
    for frame: audio_frames(*media) decoded += frame.nb_samples;
    check(decoded == RATE, tprint("ffmpeg: decoded % samples, expected %", decoded, RATE));
    sample_bytes: [] u8;
    sample_bytes.data = cast(*u8) samples.data;
    sample_bytes.count = samples.count * size_of(float32);
    print("      tone digest %\n", Blake3.to_hex(Blake3.hash(sample_bytes)));
}

// SoLoud renders with no audio device, and its speech synthesizer must make sound.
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
    peak: float32;
    for spoken peak = max(peak, abs(it));
    check(spoken.count > 4800 && peak > 0.01, tprint("soloud: rendered % samples of speech, peak %", spoken.count, peak));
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
    check(same > 0.95, tprint("chromaprint: a quieter copy matches (%)", same));
    check(different < same - 0.1, tprint("chromaprint: a different tone scores lower (%)", different));
}

// soxr: a sine resampled to a new rate is the same sine, sampled there.
test_soxr :: () {
    tone: [44100] float32;
    for *tone it.* = cast(float32) (0.5 * sin(TAU64 * 1000 * it_index / 44100.0));
    out, error := Soxr.resample(tone, 44100, 48000);
    defer array_free(out);
    check(error == "" && out.count == 48000, "soxr: one second at 48 kHz");
    worst: float64;
    for i: 4800..43199 worst = max(worst, abs(out[i] - 0.5 * sin(TAU64 * 1000 * i / 48000.0)));
    check(worst < 1.0e-4, "soxr: the analytic sine at the new rate");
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
    check(abs(measure(-23) - -23) < 0.1, "ebur128: EBU Tech 3341 case 1 is -23 LUFS");
    check(abs(measure(-33) - -33) < 0.1, "ebur128: 10 dB quieter is -33 LUFS");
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
    check(abs(Box2d.position(body).y - 94.97917) < 0.001, "box2d: free fall after one second");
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
    check(!error.kind && y.count == 4 && abs(y[0] - 2.35) < 1.0e-5 && abs(y[1] - 3.8) < 1.0e-5 && abs(y[2] - 2.1) < 1.0e-5 && abs(y[3] - 0.05) < 1.0e-5, "onnxruntime: Y = X W + b");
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

main :: () {
    test_blake3();
    test_sqlite();
    test_sqlite_vectors();
    test_llvm();
    test_sherpa();
    test_ffmpeg();
    test_faust();
    test_soloud();
    test_chromaprint();
    test_soxr();
    test_ebur128();
    test_zstd();
    test_box2d();
    test_tree_sitter();
    test_sodium();
    test_taglib();
    test_git2();
    test_onnxruntime();
    if failures { print("% FAILED\n", failures); exit(1); }
    print("all bindings passed in one program\n");
}
