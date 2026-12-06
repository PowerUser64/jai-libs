// One job that needs every binding: compose a short piece of music and publish it as a video.
//
//     LLVM         JIT-compiles the envelope that shapes each note
//     Faust        compiles a synthesizer from source and plays the melody
//     SoLoud       speaks an introduction over the music, mixing offline with no audio device
//     sherpa-onnx  writes the audio as a WAV, and with models present, speaks and transcribes a sentence
//     FFmpeg       encodes a waveform video with AAC audio to an MP4, then decodes it to check it
//     Chromaprint  confirms the encoded audio is still the same recording, by how it sounds
//     BLAKE3       fingerprints the published file
//     SQLite       catalogs the notes and the file, and answers questions about them
//
// Build and run it from the repo root with `jaic build.jai -interp -- demo`. It writes to tests/demo/out/.
// To include speech, pass the models folder, or set SHERPA_ONNX_MODELS to it (`tools/fetch_model.jai` in
// bindings/sherpa-onnx downloads them):
//     tests/demo/demo.bin bindings/sherpa-onnx/models
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Extensions/Environment";
Blake3 :: #import "blake3";
Faust  :: #import "faust";
Llvm   :: #import "llvm-faust";
Sherpa :: #import "sherpa-onnx";
Soloud :: #import "soloud";
Print  :: #import "chromaprint";
Sqlite :: #import "sqlite";
#import "ffmpeg"; // imported plainly: `for frame: audio_frames(*media)` needs it

RATE :: 48000;
FPS  :: 25;
WIDTH  :: 480;
HEIGHT :: 180;
OUT_DIR :: "tests/demo/out";

Note :: struct { name: string; hz: float32; beats: int; }

MELODY :: Note.[
    .{"A4", 440.00, 1}, .{"C5", 523.25, 1}, .{"E5", 659.25, 1}, .{"A5", 880.00, 1},
    .{"G5", 783.99, 1}, .{"E5", 659.25, 1}, .{"D5", 587.33, 1}, .{"E5", 659.25, 3},
];
SECONDS_PER_BEAT :: 0.35;

SYNTH :: #string END
    declare name "demo synth";
    import("stdfaust.lib");
    freq = hslider("freq", 440, 20, 8000, 0.01);
    process = (os.osc(freq) + 0.3 * os.osc(freq * 2) + 0.1 * os.osc(freq * 3)) * 0.5;
END;

fail :: (format: string, args: ..Any) {
    print("demo failed: ");
    print(format, ..args);
    print("\n");
    exit(1);
}

// y = x * x * (3 - 2 * x), built as LLVM IR and compiled for this CPU.
Envelope :: #type (x: float32) -> float32 #c_call;

jit_envelope :: (jit: *Llvm.Llvm_Jit) -> Envelope {
    ctx := jit.llvm_context;
    m := Llvm.module_create(ctx, "envelope");
    defer Llvm.close(*m);
    b := Llvm.builder_create(ctx);
    defer Llvm.close(*b);

    f32 := Llvm.float_type(ctx);
    fn := Llvm.add_function(m, "smooth", Llvm.function_type(f32, .[f32]));
    Llvm.position_at_end(b, Llvm.append_block(ctx, fn, "entry"));
    x := Llvm.function_param(fn, 0);
    x2 := Llvm.build_fmul(b, x, x, "x2");
    two_x := Llvm.build_fmul(b, Llvm.const_real(f32, 2), x, "two_x");
    rest := Llvm.build_fsub(b, Llvm.const_real(f32, 3), two_x, "rest");
    Llvm.build_ret(b, Llvm.build_fmul(b, x2, rest, "y"));

    verify_error := Llvm.verify_module(m);
    if verify_error fail("the envelope is invalid: %", verify_error);
    add_error := Llvm.jit_add_module(jit, *m);
    if add_error fail("the JIT refused the envelope: %", add_error);
    envelope, lookup_error := Llvm.jit_lookup(jit, "smooth", Envelope);
    if lookup_error fail("the envelope was not compiled: %", lookup_error);
    return envelope;
}

// Plays the melody, shaping each note with the JIT-compiled envelope. Free the result.
compose :: (envelope: Envelope) -> [] float32 {
    dsp, error := Faust.compile_dsp(SYNTH, sample_rate = RATE);
    if error fail("the synthesizer did not compile: %", error);
    defer Faust.close(*dsp);

    frames := 0;
    for MELODY frames += cast(int) (it.beats * SECONDS_PER_BEAT * RATE);
    song := NewArray(frames, float32);

    FADE :: 960;
    position := 0;
    for note: MELODY {
        count := cast(int) (note.beats * SECONDS_PER_BEAT * RATE);
        Faust.set_param(*dsp, "freq", note.hz);
        channels := Faust.render(*dsp, count);
        defer Faust.free_channels(channels);
        for sample, i: channels[0] {
            gain := envelope(min(1.0, cast(float32) i / FADE)) * envelope(min(1.0, cast(float32) (count - i) / FADE));
            song[position + i] = sample * gain;
        }
        position += count;
    }
    return song;
}

// Mixes speech over the song through SoLoud's offline renderer. Free the result.
add_narration :: (song: [] float32) -> [] float32 {
    engine: Soloud.Soloud;
    init_error := Soloud.init(*engine, .NULL_DRIVER, sample_rate = RATE, channels = 1);
    if init_error.code fail("SoLoud did not start: %", init_error.message);
    defer Soloud.close(*engine);

    music, music_error := Soloud.wav_from_samples(song, RATE);
    if music_error.code fail("SoLoud refused the song: %", music_error.message);
    defer Soloud.close(*music);
    speech, speech_error := Soloud.make_soloud_speech("A tune, made in Jai.");
    if speech_error.code fail("SoLoud made no speech: %", speech_error.message);
    defer Soloud.close(*speech);

    Soloud.play(engine, music, volume = 0.5);
    Soloud.play(engine, speech, volume = 1);
    return Soloud.render_until_finished(engine, max_seconds = 30);
}

draw_waveform :: (picture: Media_Frame, samples: [] float32, n: int) {
    make_writable(picture);
    plane := video_plane(picture, 0);
    for y: 0..HEIGHT - 1 {
        row := plane_row(plane, y);
        for x: 0..WIDTH * 3 - 1 row[x] = 16;
    }
    for x: 0..WIDTH - 1 {
        sample := samples[x * samples.count / WIDTH];
        y := clamp(cast(int) (HEIGHT / 2 - sample * HEIGHT * 0.45), 0, HEIGHT - 1);
        row := plane_row(plane, y);
        row[x * 3]     = cast,no_check(u8) (80 + (n * 2) % 150);
        row[x * 3 + 1] = 220;
        row[x * 3 + 2] = 160;
    }
    picture.raw.pts = n;
}

publish_video :: (path: string, song: [] float32) -> frames: int {
    writer, err := create_media(path);
    if err.code fail("cannot create %: %", path, err.message);
    defer close(*writer);
    video, video_error := add_video_stream(*writer, .{codec = .MPEG4, width = WIDTH, height = HEIGHT, frame_rate = .{num = FPS, den = 1}, bit_rate = 800000});
    if video_error.code fail("video stream: %", video_error.message);
    audio, audio_error := add_audio_stream(*writer, .{codec = .AAC, sample_rate = RATE, channels = 1, bit_rate = 96000});
    if audio_error.code fail("audio stream: %", audio_error.message);
    err = begin_writing(*writer);
    if err.code fail("cannot start writing: %", err.message);

    picture, picture_error := alloc_video_frame(WIDTH, HEIGHT, .RGB24);
    if picture_error.code fail("video frame: %", picture_error.message);
    defer close(*picture);
    PER_FRAME :: RATE / FPS;
    sound, sound_error := alloc_audio_frame(PER_FRAME, RATE, 1, .FLT);
    if sound_error.code fail("audio frame: %", sound_error.message);
    defer close(*sound);

    frames := song.count / PER_FRAME;
    for n: 0..frames - 1 {
        block: [] float32;
        block.data = song.data + n * PER_FRAME;
        block.count = PER_FRAME;

        draw_waveform(picture, block, n);
        err = write_frame(*writer, video, picture);
        if err.code fail("writing video: %", err.message);

        make_writable(sound);
        memcpy(audio_samples(sound, float32).data, block.data, PER_FRAME * size_of(float32));
        err = write_frame(*writer, audio, sound);
        if err.code fail("writing audio: %", err.message);
    }
    err = finish_writing(*writer);
    if err.code fail("cannot finish writing: %", err.message);
    return frames;
}

Decoded :: struct { video_frames_seen: int; audio_samples_seen: int; }

decode_video_count :: (path: string) -> Decoded {
    result: Decoded;
    {
        media, err := open_media(path);
        if err.code fail("cannot reopen %: %", path, err.message);
        defer close(*media);
        for frame: video_frames(*media) result.video_frames_seen += 1;
    }
    {
        media, err := open_media(path);
        if err.code fail("cannot reopen %: %", path, err.message);
        defer close(*media);
        for frame: audio_frames(*media) result.audio_samples_seen += frame.nb_samples;
    }
    return result;
}

// How alike the mix and the encoded file sound, from 0 to 1.
compare_by_sound :: (song: [] float32, path: string) -> same_song: float64, backwards: float64 {
    decoded: [..] s16;
    defer array_free(decoded);
    media, err := open_media(path);
    if err.kind != .NONE fail("cannot reopen %: %", path, err.message);
    defer close(*media);
    for frame: audio_frames(*media)
        for audio_samples(frame, float32) array_add(*decoded, cast(s16) (clamp(it, -1, 1) * 32767));

    original := NewArray(song.count, s16);
    defer array_free(original);
    for song original[it_index] = cast(s16) (clamp(it, -1, 1) * 32767);

    a, a_error := Print.fingerprint(original, RATE, 1);
    if a_error fail("cannot fingerprint the mix: %", a_error);
    defer Print.free_fingerprint(*a);
    b, b_error := Print.fingerprint(decoded, RATE, 1);
    if b_error fail("cannot fingerprint the file: %", b_error);
    defer Print.free_fingerprint(*b);

    // The check needs to be able to fail, so also compare with the song played backwards.
    for 0..original.count / 2 - 1 {
        other := original.count - 1 - it;
        original[it], original[other] = original[other], original[it];
    }
    c, c_error := Print.fingerprint(original, RATE, 1);
    if c_error fail("cannot fingerprint the reversed mix: %", c_error);
    defer Print.free_fingerprint(*c);
    return Print.similarity(a.raw, b.raw), Print.similarity(c.raw, b.raw);
}

Summary :: struct { notes: int; seconds: float64; highest: string; }

catalog :: (path: string, digest: string, frames: int, wav: string) {
    if file_exists(path) file_delete(path);
    db, err := Sqlite.open_sqlite(path);
    if err.code fail("cannot open the catalog: %", err.message);
    defer Sqlite.close(*db);
    Sqlite.exec(db, "create table notes(position int, name text, hz real, seconds real)");
    Sqlite.exec(db, "create table files(path text, blake3 text, video_frames int)");
    {
        tx := Sqlite.begin(db);
        defer Sqlite.rollback(*tx);
        for MELODY Sqlite.exec(db, "insert into notes values (?, ?, ?, ?)", it_index, it.name, cast(float64) it.hz, cast(float64) (it.beats * SECONDS_PER_BEAT));
        Sqlite.exec(db, "insert into files values (?, ?, ?)", wav, "", 0);
        Sqlite.exec(db, "insert into files values (?, ?, ?)", "song.mp4", digest, frames);
        Sqlite.commit(*tx);
    }
    summary, query_error := Sqlite.query_row(db, Summary, "select count(*) as notes, sum(seconds) as seconds, (select name from notes order by hz desc limit 1) as highest from notes");
    if query_error.code fail("catalog query: %", query_error.message);
    stored, stored_error := Sqlite.query_value(db, string, "select blake3 from files where path = 'song.mp4'");
    if stored_error.code || stored != digest fail("the catalog lost the digest");
    print("sqlite       % notes, % s long, highest note %, digest stored and read back\n", summary.notes, formatFloat(summary.seconds, trailing_width = 2, zero_removal = .NO), summary.highest);
}

// Only with models: speak a sentence, then recognize what was spoken.
speak_and_listen :: (folder: string) {
    voice := tprint("%/vits-piper-en_US-amy-low", folder);
    ears  := tprint("%/sherpa-onnx-zipformer-small-en-2023-06-26", folder);
    if !file_exists(voice) || !file_exists(ears) {
        print("sherpa-onnx  no models in %, so skipping speech\n", folder);
        return;
    }
    SENTENCE :: "the quick brown fox jumps over the lazy dog";
    tts_config, tts_config_error := Sherpa.tts_config_from_folder(voice);
    if tts_config_error fail("voice: %", tts_config_error);
    tts, tts_error := Sherpa.open_tts(tts_config);
    if tts_error fail("voice: %", tts_error);
    defer Sherpa.close(*tts);
    spoken, spoken_error := Sherpa.generate(tts, SENTENCE);
    if spoken_error fail("speaking: %", spoken_error);
    defer Sherpa.close(*spoken);

    config, config_error := Sherpa.offline_config_from_folder(ears);
    if config_error fail("recognizer: %", config_error);
    recognizer, recognizer_error := Sherpa.open_recognizer(config);
    if recognizer_error fail("recognizer: %", recognizer_error);
    defer Sherpa.close(*recognizer);
    print("sherpa-onnx  said \"%\", heard \"%\"\n", SENTENCE, Sherpa.transcribe(recognizer, spoken.samples, spoken.sample_rate));
}

main :: () {
    make_directory_if_it_does_not_exist(OUT_DIR, recursive = true);
    set_ffmpeg_log_level(.ERROR);
    wav_path := tprint("%/song.wav", OUT_DIR);
    mp4_path := tprint("%/song.mp4", OUT_DIR);
    db_path  := tprint("%/catalog.db", OUT_DIR);

    jit, jit_error := Llvm.llvm_jit_create();
    if jit_error fail("cannot start the JIT: %", jit_error);
    defer Llvm.close(*jit);
    envelope := jit_envelope(*jit);
    major, minor, patch := Llvm.llvm_version();
    print("llvm         % % % JIT: envelope(0.5) = %\n", major, minor, patch, envelope(0.5));
    if abs(envelope(0.5) - 0.5) > 0.0001 || envelope(1) != 1 fail("the envelope computed the wrong values");

    melody := compose(envelope);
    defer array_free(melody);
    peak: float32;
    for melody peak = max(peak, abs(it));
    print("faust        % rendered % samples, peak %\n", Faust.faust_version(), melody.count, peak);
    if peak < 0.2 fail("the melody is silent");

    song := add_narration(melody);
    defer array_free(song);
    if song.count < melody.count fail("the mix has % samples, fewer than the % in the melody", song.count, melody.count);
    difference: float32;
    for melody difference = max(difference, abs(song[it_index] - it * 0.5));
    print("soloud       mixed % samples offline; speech moved the mix by up to %\n", song.count, difference);
    if difference < 0.01 fail("the speech is not in the mix");

    write_error := Sherpa.write_wave(wav_path, song, RATE);
    if write_error fail("cannot write %: %", wav_path, write_error);
    wave, wave_error := Sherpa.read_wave(wav_path);
    if wave_error fail("cannot read %: %", wav_path, wave_error);
    if wave.samples.count != song.count fail("the WAV has % samples, not %", wave.samples.count, song.count);
    Sherpa.close(*wave);
    print("sherpa-onnx  % wrote %\n", Sherpa.sherpa_version(), wav_path);

    frames := publish_video(mp4_path, song);
    decoded := decode_video_count(mp4_path);
    print("ffmpeg       % wrote %: % video frames, % audio samples\n", ffmpeg_version(), mp4_path, decoded.video_frames_seen, decoded.audio_samples_seen);
    if decoded.video_frames_seen != frames fail("decoded % video frames, wrote %", decoded.video_frames_seen, frames);
    expected := frames * RATE / FPS;
    if abs(decoded.audio_samples_seen - expected) > 2048 fail("decoded % audio samples, expected about %", decoded.audio_samples_seen, expected);

    likeness, backwards := compare_by_sound(song, mp4_path);
    print("chromaprint  % the MP4 sounds % alike to the mix, and % alike to it played backwards\n", Print.chromaprint_version(), likeness, backwards);
    if likeness < 0.8 || backwards >= likeness fail("the encoded audio no longer sounds like the mix");

    bytes, read_ok := read_entire_file(mp4_path);
    if !read_ok fail("cannot read %", mp4_path);
    defer free(bytes);
    digest := Blake3.to_hex(Blake3.hash(bytes));
    print("blake3       % %\n", Blake3.blake3_version(), digest);

    catalog(db_path, digest, frames, wav_path);

    args := get_command_line_arguments();
    models := environment_variable("SHERPA_ONNX_MODELS");
    if args.count > 1 models = args[1];
    if !models models = "bindings/sherpa-onnx/models";
    speak_and_listen(models);

    print("done: see % for the video, the audio and the catalog\n", OUT_DIR);
}
