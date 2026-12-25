// One job that needs many of the libraries here: compose a short piece of music and publish it as a video, a podcast
// file and a signed release.
//
//     LLVM         JIT-compiles the envelope that shapes each note
//     Faust        compiles a synthesizer from source and plays the melody
//     midi         names the notes from their pitches, and writes the score as a Standard MIDI File
//     SoLoud       speaks an introduction over the music, mixing offline with no audio device
//     ebur128      measures the mix's loudness and sets it to -18 LUFS
//     sherpa-onnx  writes the audio as a WAV, and with its models present, speaks and transcribes a sentence
//     miniaudio    decodes that WAV again to check it, and plays the mix on its null backend, which needs no sound card
//     kbtextshape  shapes the title, in the font library's built-in Noto Sans
//     font         lays out and rasterizes the shaped title for the video
//     FFmpeg       encodes a waveform video with AAC audio to an MP4, then decodes it to check it
//     Chromaprint  confirms the encoded audio is still the same recording, by how it sounds
//     opus         writes the mix as an Ogg Opus file too
//     taglib       tags both files with the title and artist, and reads the tags and length back
//     soxr         makes a 44.1 kHz copy of the mix, which ebur128 measures as loud as the original
//     whisper      with its model and sherpa-onnx's present, transcribes sherpa-onnx's sentence too (on ggml)
//     BLAKE3       fingerprints both published files
//     sodium       signs both fingerprints with Ed25519
//     SQLite       catalogs the notes and both files, and answers questions about them
//     zstd         compresses the catalog for the release
//     testkit      measures the notes' pitches and how the encoded audio lines up with the mix, for the checks
//
// Not here, as they don't serve this job: box2d, tree-sitter, git2, onnxruntime (sherpa-onnx carries its own), rnnoise
// (nothing here is noisy), llama, and the libraries for building plugins (audio-plugin, clap, vst3, lv2, audio-unit) and
// tests (realtime, dsp). tests/integration/all_bindings.jai links and checks every binding and library in one
// program.
//
// Build and run it from the repo root with `jaic build.jai -interp -- demo`. It writes to out/ beside the program
// (tests/demo/out/), and runs from any folder. To include speech, pass the models folder, or set SHERPA_ONNX_MODELS to
// it (`tools/fetch_model.jai` in bindings/sherpa-onnx downloads them, under the names `offline` and `voice`):
//     tests/demo/demo.bin bindings/sherpa-onnx/models
// whisper also needs its model, in bindings/whisper/models or WHISPER_MODELS (`tools/fetch_model.jai` there). Without
// them that part is skipped, and the last lines say so. With JAI_LIBS_REQUIRE_MODELS set, as in the integration workflow, it
// fails instead.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "System";
#import "Extensions/Environment";
Blake3 :: #import "blake3";
Faust  :: #import "faust";
Llvm   :: #import "llvm-faust";
Sherpa :: #import "sherpa-onnx";
Soloud :: #import "soloud";
Print  :: #import "chromaprint";
Sqlite :: #import "sqlite";
Loudness :: #import "ebur128";
Audio  :: #import "miniaudio";
Shape  :: #import "kbtextshape";
Opus   :: #import "opus";
Tags   :: #import "taglib";
Soxr   :: #import "soxr";
Ggml   :: #import "ggml";
Whisper :: #import "whisper";
Sodium :: #import "sodium";
Zstd   :: #import "zstd";
Font   :: #import "font";
Midi   :: #import "midi";
Testkit :: #import "testkit";
#import "ffmpeg"; // imported plainly: `for frame: audio_frames(*media)` needs it
#load "../loudness_match.jai";
#load "../number_checks.jai";
#load "../repository.jai";

RATE :: 48000;
FPS  :: 25;
WIDTH  :: 480;
HEIGHT :: 180;
TITLE  :: "A Tune, Made in Jai";   // it has kerned pairs, so the two shapers below must agree on kerning
LOUDNESS_TARGET :: -18.0;   // LUFS

// The folder holding this program, ending in a slash, and the repository, which is somewhere above it.
HERE: string;
REPO: string;
OUT_DIR: string;

Note :: struct { name: string; hz: float32; beats: int; }

MELODY :: Note.[
    .{"A4", 440.00, 1}, .{"C5", 523.25, 1}, .{"E5", 659.25, 1}, .{"A5", 880.00, 1},
    .{"G5", 783.99, 1}, .{"E5", 659.25, 1}, .{"D5", 587.33, 1}, .{"E5", 659.25, 3},
];
SECONDS_PER_BEAT :: 0.35;
// The same tune as MIDI keys, where 69 is A4, 440 Hz, and each semitone is a factor of 2^(1/12).
MELODY_KEYS  :: int.[69, 72, 76, 81, 79, 76, 74, 76];
MELODY_BEATS :: int.[1, 1, 1, 1, 1, 1, 1, 3];

// The narration's length (20240 samples at 11025 Hz), and how loud each eighth of it is, come from SoLoud's synthesizer,
// tts.cpp and klatt.cpp, run by itself.
NARRATION :: "A tune, made in Jai.";
NARRATION_SECONDS :: 20240.0 / 11025;
NARRATION_EIGHTHS :: float64.[0.1466, 0.1621, 0.0209, 0.1414, 0.0655, 0.0704, 0.1280, 0.0858];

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

checks := 0;
skips: [..] string;

// What the work must give. Anything else that goes wrong calls fail directly.
check :: (ok: bool, format: string, args: ..Any) {
    checks += 1;
    if !ok fail(format, ..args);
}

skip :: (what: string) {
    if environment_variable("JAI_LIBS_REQUIRE_MODELS") fail("%, and JAI_LIBS_REQUIRE_MODELS is set", what);
    print("skip         %\n", what);
    array_add(*skips, copy_string(what));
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
mix :: (song: [] float32, with_speech: bool) -> [] float32 {
    engine: Soloud.Soloud;
    init_error := Soloud.init(*engine, .NULL_DRIVER, sample_rate = RATE, channels = 1);
    if init_error.code fail("SoLoud did not start: %", init_error.message);
    defer Soloud.close(*engine);

    music, music_error := Soloud.wav_from_samples(song, RATE);
    if music_error.code fail("SoLoud refused the song: %", music_error.message);
    defer Soloud.close(*music);
    speech, speech_error := Soloud.make_soloud_speech(NARRATION);
    if speech_error.code fail("SoLoud made no speech: %", speech_error.message);
    defer Soloud.close(*speech);

    Soloud.play(engine, music, volume = 0.5);
    if with_speech Soloud.play(engine, speech, volume = 1);
    return Soloud.render_until_finished(engine, max_seconds = 30);
}

// What the speech adds to the mix must be the narration: these words, for as long as they take, and then nothing.
add_narration :: (song: [] float32) -> [] float32 {
    mixed := mix(song, with_speech = true);
    music := mix(song, with_speech = false);
    defer array_free(music);
    check(mixed.count == music.count && music.count >= song.count, "the mix has % samples, % without the speech, and the melody %", mixed.count, music.count, song.count);
    lag := Testkit.signal_delay(array_view(song, 0, RATE), array_view(music, 0, RATE), 20);
    // SoLoud gives the melody back one sample late.
    check(is_above(lag.correlation, 0.99) && abs(lag.samples) <= 1, "the music in the mix isn't the melody: correlation % at % samples", lag.correlation, lag.samples);
    added := NewArray(mixed.count, float32);
    defer array_free(added);
    for * added it.* = mixed[it_index] - music[it_index];
    length := cast(int) (NARRATION_SECONDS * RATE);
    match := loudness_match(added, length, NARRATION_EIGHTHS);
    after: float32;
    for length + RATE / 20..added.count - 1 after = Testkit.max_or_nan(after, abs(added[it]));
    peak := Testkit.signal_peak(added);
    print("soloud       mixed % samples offline; the speech adds up to %, as loud in each eighth as it should be (cosine %)\n", mixed.count, peak, match);
    check(is_above(peak, 0.1) && is_above(match, 0.995), "the speech is not in the mix: it adds up to %, and matches the narration by %", peak, match);
    check(is_below(after, 0.001), "the speech goes on too long: % after it should have ended", after);
    return mixed;
}

draw_waveform :: (picture: Media_Frame, samples: [] float32, n: int) {
    make_writable(picture);
    plane := video_plane(picture, 0);
    for y: 0..HEIGHT - 1 {
        row := plane_row(plane, y);
        for x: 0..WIDTH * 3 - 1 row[x] = 16;
        if y < TITLE_HEIGHT for x: 0..WIDTH - 1 {
            coverage := cast(int) title_mask.pixels[y * WIDTH + x];
            if coverage for k: 0..2 row[x * 3 + k] = cast(u8) (16 + (255 - 16) * coverage / 255);
        }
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

// All of a file's first channel, as FFmpeg decodes it. Free the result.
decode_audio :: (path: string) -> [..] float32 {
    decoded: [..] float32;
    media, err := open_media(path);
    if err.kind != .NONE fail("cannot reopen %: %", path, err.message);
    defer close(*media);
    for frame: audio_frames(*media) {
        if frame.sample_format == .FLTP array_add(*decoded, ..audio_samples(frame, float32, 0));
        else if frame.sample_format == .FLT && frame.ch_layout.nb_channels == 1 array_add(*decoded, ..audio_samples(frame, float32));
        else fail("% decodes to samples this can't read", path);
    }
    return decoded;
}

// How alike the mix and the encoded file sound, from 0 to 1.
compare_by_sound :: (song: [] float32, path: string) -> same_song: float64, backwards: float64 {
    heard := decode_audio(path);
    defer array_free(heard);
    decoded := NewArray(heard.count, s16);
    defer array_free(decoded);
    for heard decoded[it_index] = cast(s16) (clamp(it, -1, 1) * 32767);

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

// Catalogs the notes and the two published files, and reads every row back.
catalog :: (path: string, mp4_digest: string, opus_digest: string, frames: int) {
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
        Sqlite.exec(db, "insert into files values (?, ?, ?)", "song.mp4", mp4_digest, frames);
        Sqlite.exec(db, "insert into files values (?, ?, ?)", "song.opus", opus_digest, 0);
        Sqlite.commit(*tx);
    }
    // Each note in order, its pitch as equal temperament gives it.
    Row :: struct { name: string; hz: float64; seconds: float64; }
    NAMES :: string.["A4", "C5", "E5", "A5", "G5", "E5", "D5", "E5"];
    rows, rows_error := Sqlite.query_all(db, Row, "select name, hz, seconds from notes order by position");
    check(!rows_error.code && rows.count == NAMES.count, "the catalog holds % notes, not %", rows.count, NAMES.count);
    for rows check(it.name == NAMES[it_index] && is_below(abs(it.hz - key_hz(MELODY_KEYS[it_index])), 0.01) && is_below(abs(it.seconds - MELODY_BEATS[it_index] * 0.35), 1.0e-6),
                   "the catalog's note % is %, % Hz, % s", it_index, it.name, it.hz, it.seconds);
    summary, query_error := Sqlite.query_row(db, Summary, "select count(*) as notes, sum(seconds) as seconds, (select name from notes order by hz desc limit 1) as highest from notes");
    if query_error.code fail("catalog query: %", query_error.message);
    check(summary.notes == 8 && is_below(abs(summary.seconds - 3.5), 1.0e-6) && summary.highest == "A5", "the catalog has % notes, % s long, the highest %", summary.notes, summary.seconds, summary.highest);
    files, files_error := Sqlite.query_value(db, string, "select group_concat(path || ' ' || blake3 || ' ' || video_frames, ', ') from (select * from files order by path)");
    check(!files_error.code && files == tprint("song.mp4 % %, song.opus % 0", mp4_digest, frames, opus_digest), "the catalog's files are %", files);
    print("sqlite       % notes, % s long, highest note %, and both digests, all read back\n", summary.notes, formatFloat(summary.seconds, trailing_width = 2, zero_removal = .NO), summary.highest);
}

key_hz :: (key: int) -> float64 { return 440 * pow(2.0, (key - 69) / 12.0); }

// Only with models: speak a sentence, then recognize what was spoken.
speak_and_listen :: (folder: string) {
    voice := tprint("%/vits-piper-en_US-kristin-medium", folder);
    ears  := tprint("%/sherpa-onnx-zipformer-small-en-2023-06-26", folder);
    if !file_exists(voice) || !file_exists(ears) {
        skip(tprint("sherpa-onnx's voice and recognizer: no models in %, so no sentence is spoken or transcribed", folder));
        return;
    }
    SENTENCE :: "the quick brown fox jumps over the lazy dog";
    tts_config, tts_config_error := Sherpa.tts_config_from_folder(voice);
    if tts_config_error fail("voice: %", tts_config_error);
    // The words it says, as phonemes: sherpa-onnx's tests have them too. And no randomness, so that it's heard the same each
    // time; the C API takes 0 for "the default".
    tts_config.model.vits.lexicon = tprint("%bindings/sherpa-onnx/tests/lexicon.txt", REPO);
    tts_config.model.vits.noise_scale = 1.0e-20;
    tts_config.model.vits.noise_scale_w = 1.0e-20;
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
    heard := Sherpa.transcribe(recognizer, spoken.samples, spoken.sample_rate);
    print("sherpa-onnx  said \"%\", heard \"%\"\n", SENTENCE, heard);
    check(to_lower_copy(heard,, temp) == SENTENCE, "sherpa-onnx didn't hear \"%\"", SENTENCE);
    captions(spoken.samples, spoken.sample_rate, SENTENCE);
}

// The score as MIDI: each note's key comes from its pitch, and must have the note's name.
write_score :: (path: string) {
    smf := Midi.make_smf(.FORMAT_0, 480);
    defer Midi.free_smf(*smf);
    track := Midi.add_track(*smf);
    Midi.add(track, Midi.smf_tempo_event(0, Midi.smf_tempo_from_bpm(60 / SECONDS_PER_BEAT)));
    tick := 0;
    for MELODY {
        key := cast(int) floor(Midi.frequency_to_note(it.hz) + 0.5);
        check(Midi.note_name(key) == it.name, "% Hz is MIDI key %, %, not %", it.hz, key, Midi.note_name(key), it.name);
        Midi.add_note(track, tick, it.beats * 480, 0, key, 100);
        tick += it.beats * 480;
    }
    error := Midi.save_smf(smf, path);
    if error.kind != .NONE fail("cannot write %: %", path, Midi.error_text(error));
    back, read_error := Midi.load_smf(path);
    defer Midi.free_smf(*back);
    if read_error.kind != .NONE fail("cannot read %: %", path, Midi.error_text(read_error));
    // Each note of the tune in order: its key, when it starts and when it ends, with 480 ticks to a beat of 0.35 s.
    map := Midi.make_tempo_map(back);
    defer Midi.free_tempo_map(*map);
    notes, ended, beat := 0, 0, 0;
    for back.tracks[0].events if it.kind == .MIDI {
        seconds := Midi.ticks_to_seconds(map, cast(float64) it.tick);
        if Midi.is_note_on(it.message) {
            check(notes < MELODY_KEYS.count && it.message.key == MELODY_KEYS[notes] && it.tick == beat * 480 && is_below(abs(seconds - beat * 0.35), 1.0e-4),
                  "%'s note % is key % at tick %, % s", path, notes, it.message.key, it.tick, seconds);
            beat += MELODY_BEATS[notes];
            notes += 1;
        } else if Midi.is_note_off(it.message) {
            check(ended == notes - 1 && it.message.key == MELODY_KEYS[ended] && it.tick == beat * 480, "%'s note % ends, as key %, at tick %", path, ended, it.message.key, it.tick);
            ended += 1;
        }
    }
    check(notes == MELODY_KEYS.count && ended == notes, "% has % notes, and % of them end, not %", path, notes, ended, MELODY_KEYS.count);
    print("midi         % % notes, named from their pitches, written to %\n", Midi.midi_version(), notes, path);
}

// Sets the mix to LOUDNESS_TARGET. Loudness scales with gain, so measuring again must give the target.
normalize_loudness :: (song: [] float32) {
    before, error := Loudness.measure_loudness(song, channels = 1, sample_rate = RATE);
    if error.kind != .NONE fail("cannot measure the mix's loudness: %", Loudness.error_text(error));
    gain := cast(float32) pow(10.0, (LOUDNESS_TARGET - before.integrated) / 20);
    for * song it.* *= gain;
    after, after_error := Loudness.measure_loudness(song, channels = 1, sample_rate = RATE);
    check(after_error.kind == .NONE && is_at_most(abs(after.integrated - LOUDNESS_TARGET), 0.05), "the mix measures % LUFS, not %", after.integrated, LOUDNESS_TARGET);
    check(is_at_most(after.sample_peak, 1), "setting the loudness would clip: peak %", after.sample_peak);
    print("ebur128      the mix was % LUFS; now % LUFS, peak % dBFS\n", formatFloat(before.integrated, trailing_width = 1), formatFloat(after.integrated, trailing_width = 1), formatFloat(20 * log(after.sample_peak) / log(10.0), trailing_width = 1));
}

// miniaudio, an independent WAV reader, gets the mix back from sherpa-onnx's 16-bit file: its s16 to float is x / 32768,
// and sherpa-onnx's float to s16 truncates x * 32767, so within 2 steps of 16 bits.
check_wav :: (path: string, song: [] float32) {
    decoded, error := Audio.decode_audio_file(path);
    defer Audio.free_decoded_audio(*decoded);
    if error.kind != .NONE fail("miniaudio cannot read %: %", path, Audio.error_text(error));
    check(decoded.frames == song.count && decoded.channels == 1 && decoded.sample_rate == RATE, "miniaudio read % frames of % channels at %", decoded.frames, decoded.channels, decoded.sample_rate);
    worst: float64;
    for decoded.samples worst = Testkit.max_or_nan(worst, abs(it - song[it_index]));
    check(is_at_most(worst, 2.0 / 32768), "the WAV differs from the mix by %", worst);
    print("miniaudio    % read % back: % frames, within % of 16 bits\n", Audio.miniaudio_version(), path, decoded.frames, formatFloat(worst * 32768, trailing_width = 2));
}

Preview :: struct {
    samples: [] float32;
    position: s64;      // written by miniaudio's audio thread
    played: [RATE] float32;  // what it gave the device
}

preview_period :: (p: *Preview, output: [] float, input: [] float, frames: int) {
    for * output {
        it.* = ifx p.position < p.samples.count then p.samples[p.position] else 0;
        p.position += 1;
    }
    first := p.position - frames;
    for output if first + it_index < p.played.count p.played[first + it_index] = it;
}

// Plays the first second on miniaudio's null backend, which keeps a real device's time without a sound card or sound.
preview :: (song: [] float32) {
    audio, error := Audio.open_miniaudio(.NULL);
    if error.kind != .NONE fail("miniaudio's null backend: %", Audio.error_text(error));
    defer Audio.close(*audio);
    p := New(Preview);
    defer free(p);
    p.samples = song;
    device, device_error := Audio.open_device(*audio, .{kind = .PLAYBACK, sample_rate = RATE, playback_channels = 1}, p, preview_period);
    if device_error.kind != .NONE fail("miniaudio's null device: %", Audio.error_text(device_error));
    defer Audio.close(*device);
    started := seconds_since_init();
    if Audio.start(*device).kind != .NONE fail("miniaudio's null device didn't start");
    while p.position < RATE && seconds_since_init() - started < 10 sleep_milliseconds(5);
    elapsed := seconds_since_init() - started;
    Audio.stop(*device);
    // The device keeps time, so a second of audio can't go in much less than a second.
    check(p.position >= RATE && is_at_least(elapsed, 0.9), "the null device played % samples in % s", p.position, elapsed);
    check(memcmp(p.played.data, song.data, size_of(type_of(p.played))) == 0 && is_above(Testkit.signal_peak(p.played), 0.05), "the null device wasn't given the mix's first second");
    print("miniaudio    played the first second on \"%\" in % s\n", device.playback_name, formatFloat(elapsed, trailing_width = 2));
}

// The title's coverage, WIDTH by TITLE_HEIGHT, drawn at the top of every frame.
TITLE_HEIGHT :: 32;
title_mask: Font.Font_Bitmap;

// kbtextshape shapes the title in the font library's built-in Noto Sans, and the font library lays it out and draws it.
make_title :: () {
    face := Font.font_noto_sans();
    shaper: Shape.Shaper;
    defer Shape.close(*shaper);
    _, font_error := Shape.add_font(*shaper, cast([] u8) Font.FONT_NOTO_SANS_DATA);
    if font_error fail("kbtextshape cannot use the built-in font: %", font_error);
    shaped, error := Shape.shape(*shaper, TITLE);
    defer Shape.free_shaped_text(*shaped);
    if error fail("kbtextshape cannot shape the title: %", error);
    glyphs := NewArray(shaped.glyphs.count, Font.Font_Shaped_Glyph,, temp);
    for shaped.glyphs glyphs[it_index] = .{glyph = it.id, cluster = it.cluster, x_advance = it.x_advance, y_advance = it.y_advance, x_offset = it.x_offset, y_offset = it.y_offset};
    layout := Font.layout_shaped(*face, TITLE, glyphs, .{size = 20});
    defer Font.free_layout(*layout);
    // For Latin text with kerning, the font library's own simple shaper gives the same line.
    own := Font.layout_text(*face, TITLE, .{size = 20});
    defer Font.free_layout(*own);
    check(own.width == layout.width && own.glyphs.count == layout.glyphs.count, "kbtextshape's title is % wide, the font library's %", layout.width, own.width);

    cache := Font.make_glyph_cache(face);
    defer Font.free_glyph_cache(*cache);
    title_mask.width = WIDTH;
    title_mask.height = TITLE_HEIGHT;
    title_mask.pixels = NewArray(WIDTH * TITLE_HEIGHT, u8);
    Font.draw_layout(*cache, *layout, *title_mask, 8, 4 + cast(int) (layout.ascender / 64));
    ink := 0;
    for title_mask.pixels if it > 128 ink += 1;
    check(ink >= 100, "the title has only % inked pixels", ink);
    print("kbtextshape  % shaped \"%\" as % glyphs, % px wide, as the font library's own shaper does\n", Shape.kbtextshape_version(), TITLE, shaped.glyphs.count, layout.width / 64);
}

// How much brighter the title is than the background behind it, in the first frame of the MP4: decoding must keep it.
title_contrast :: (path: string) -> float64 {
    media, err := open_media(path);
    if err.code fail("cannot reopen %: %", path, err.message);
    defer close(*media);
    for frame: video_frames(*media) {
        if frame.pixel_format != .YUV420P fail("the video decodes as %, not yuv420p", pixel_format_name(frame.pixel_format));
        luma := video_plane(frame, 0);
        ink, ink_count, ground, ground_count: float64;
        for y: 0..TITLE_HEIGHT - 1 {
            row := plane_row(luma, y);
            for x: 0..WIDTH - 1 {
                coverage := title_mask.pixels[y * WIDTH + x];
                if coverage > 200 { ink += row[x]; ink_count += 1; }
                else if coverage == 0 { ground += row[x]; ground_count += 1; }
            }
        }
        return ink / ink_count - ground / ground_count;
    }
    fail("% has no video frames", path);
    return 0;
}

// How much brighter the waveform is than the rest of the picture below the title, on average over the MP4's frames, in the
// worst of them, and how much brighter than that where the mix an eighth of a second later would have put it.
waveform_contrast :: (path: string, song: [] float32) -> mean: float64, worst: float64, elsewhere: float64 {
    media, err := open_media(path);
    if err.code fail("cannot reopen %: %", path, err.message);
    defer close(*media);
    PER_FRAME :: RATE / FPS;
    brightness :: (luma: Media_Video_Plane, samples: [] float32) -> float64 {
        sum: float64;
        for x: 0..WIDTH - 1 {
            // Full scale is 45% of the height, up from the middle.
            y := cast(int) (90 - samples[x * 1920 / 480] * 81);
            sum += plane_row(luma, clamp(y, 0, 179))[x];
        }
        return sum / WIDTH;
    }
    sum, other: float64;
    worst: float64 = 255;
    n := 0;
    for frame: video_frames(*media) {
        if (n + 4) * PER_FRAME > song.count break;
        luma := video_plane(frame, 0);
        ground: float64;
        for y: TITLE_HEIGHT..HEIGHT - 1 for array_view(plane_row(luma, y), 0, WIDTH) ground += it;
        ground /= (HEIGHT - TITLE_HEIGHT) * WIDTH;
        here := brightness(luma, array_view(song, n * PER_FRAME, PER_FRAME)) - ground;
        sum += here;
        other += brightness(luma, array_view(song, (n + 3) * PER_FRAME, PER_FRAME)) - ground;
        worst = Testkit.min_or_nan(worst, here);
        n += 1;
    }
    if !n fail("% has no video frames", path);
    return sum / n, worst, other / n;
}

// Tags a file with the title and artist, and reads them and its length back.
tag :: (path: string, song: [] float32) -> length_ms: int {
    {
        file, error := Tags.open_tag_file(path);
        defer Tags.close(*file);
        if error.kind != .NONE fail("taglib cannot open %: %", path, Tags.error_text(error));
        if Tags.set_title(*file, TITLE).kind != .NONE || Tags.set_artist(*file, "jai-libs").kind != .NONE || Tags.save(*file).kind != .NONE fail("taglib cannot tag %", path);
    }
    file, error := Tags.open_tag_file(path);
    defer Tags.close(*file);
    tags, tags_error := Tags.tags(file,, temp);
    check(error.kind == .NONE && tags_error.kind == .NONE && tags.title == TITLE && tags.artist == "jai-libs", "% doesn't keep its tags: \"%\" by \"%\"", path, tags.title, tags.artist);
    properties, properties_error := Tags.audio_properties(file);
    if properties_error.kind != .NONE fail("taglib cannot read %'s length", path);
    return properties.length_ms;
}

// A CD-rate copy of the mix, resampled by soxr. Resampling keeps the loudness, as ebur128 measures it, and the sound: 147
// samples at 44.1 kHz last as long as 160 at 48 kHz, so every 147th must be the mix's own.
cd_copy :: (song: [] float32, path: string) {
    CD_RATE :: 44100;
    cd, error := Soxr.resample(song, RATE, CD_RATE);
    defer array_free(cd);
    // All of it, rounded to the nearest whole sample at the new rate.
    check(!error && cd.count == (song.count * CD_RATE + RATE / 2) / RATE, "soxr made % samples from %: %", cd.count, song.count, error);
    summary, loudness_error := Loudness.measure_loudness(cd, channels = 1, sample_rate = CD_RATE);
    check(loudness_error.kind == .NONE && is_at_most(abs(summary.integrated - LOUDNESS_TARGET), 0.1), "the 44.1 kHz copy measures % LUFS, not %", summary.integrated, LOUDNESS_TARGET);
    write_error := Sherpa.write_wave(path, cd, CD_RATE);
    if write_error fail("cannot write %: %", path, write_error);
    decoded, read_error := Audio.decode_audio_file(path);
    defer Audio.free_decoded_audio(*decoded);
    check(read_error.kind == .NONE && decoded.sample_rate == CD_RATE && decoded.channels == 1 && decoded.frames == cd.count, "miniaudio read % frames of % channels at % from %", decoded.frames, decoded.channels, decoded.sample_rate, path);
    off, total: float64;
    for 0..decoded.frames / 147 - 1 {
        off += (decoded.samples[it * 147] - song[it * 160]) * (decoded.samples[it * 147] - song[it * 160]);
        total += song[it * 160] * song[it * 160];
    }
    difference := 10 * log(off / total) / log(10.0);
    print("soxr         % resampled the mix to 44.1 kHz, still % LUFS, and within % dB of it sample for sample: %\n", Soxr.soxr_version(), formatFloat(summary.integrated, trailing_width = 2), formatFloat(difference, trailing_width = 1), path);
    check(is_above(total, 0) && is_below(difference, -50), "the 44.1 kHz copy isn't the mix: they differ by % dB", difference);
}

// Only with whisper's model: whisper transcribes what sherpa-onnx's voice said, at its 16 kHz (by soxr if need be).
captions :: (spoken: [] float32, rate: int, sentence: string) {
    folder := environment_variable("WHISPER_MODELS");
    if !folder folder = tprint("%bindings/whisper/models", REPO);
    model := tprint("%/ggml-tiny.en.bin", folder);
    if !file_exists(model) {
        skip(tprint("whisper: no model in %, so no captions", folder));
        return;
    }
    speech := spoken;
    if rate != 16000 {
        resample_error: string;
        speech, resample_error = Soxr.resample(spoken, cast(float64) rate, 16000,, temp);
        if resample_error fail("soxr: %", resample_error);
    }
    Ggml.set_ggml_log_level(.ERROR);
    w, error := Whisper.open_whisper(model);
    if error.kind != .NONE fail("whisper: %", Whisper.error_text(error));
    defer Whisper.close(*w);
    transcript, transcribe_error := Whisper.transcribe(*w, speech, .{threads = 4});
    defer Whisper.free_transcript(*transcript);
    if transcribe_error.kind != .NONE fail("whisper: %", Whisper.error_text(transcribe_error));
    builder: String_Builder;
    for transcript.segments append(*builder, it.text);
    heard := builder_to_string(*builder,, temp);
    print("whisper      % on ggml % heard \"%\"\n", Whisper.whisper_version(), Ggml.ggml_version(), trim(heard));
    // The sentence, but for capitals and punctuation.
    words: String_Builder;
    for cast([] u8) trim(heard) {
        if it >= #char "A" && it <= #char "Z" append(*words, it + 32);
        else if (it >= #char "a" && it <= #char "z") || it == #char " " append(*words, it);
    }
    check(builder_to_string(*words,, temp) == sentence, "whisper didn't hear \"%\"", sentence);
}

// Fingerprints a published file with BLAKE3 and signs the fingerprint, writing both beside the file.
sign_release :: (file: string, pair: Sodium.Ed25519_Key_Pair) -> digest: string {
    bytes, ok := read_entire_file(file);
    if !ok fail("cannot read %", file);
    defer free(bytes);
    digest := Blake3.to_hex(Blake3.hash(bytes));
    signature := Sodium.sign(digest, pair.secret_key);
    text := tprint("blake3 %\ned25519 signature %\npublic key %\n", digest, Sodium.encode_hex(signature,, temp), Sodium.encode_hex(pair.public_key,, temp));
    if !write_entire_file(tprint("%.sig", file), text) fail("cannot write %.sig", file);
    return digest;
}

// What someone who downloaded the file and its .sig does: hash the file, a piece at a time here, and check the signature
// with the public key they know. Returns the file's digest if it's the one signed, and nothing otherwise.
verify_release :: (file: string, public_key: Sodium.Ed25519_Public_Key) -> digest: string {
    text, text_ok := read_entire_file(tprint("%.sig", file));
    source, opened := file_open(file);
    if !text_ok || !opened fail("cannot read % and its signature", file);
    defer free(text);
    defer file_close(*source);
    h: Blake3.Hasher;
    Blake3.init(*h);
    total := 0;
    while true {
        piece: [10000] u8;
        read_ok, count := file_read(source, piece.data, piece.count);
        if !read_ok fail("cannot read %", file);
        if !count break;
        Blake3.update(*h, array_view(piece, 0, count));
        total += count;
    }
    digest := Blake3.to_hex(Blake3.finalize(*h));
    if !total || !begins_with(text, tprint("blake3 %\n", digest)) return "";
    _, _, rest := split_from_left(text, "ed25519 signature ");
    hex, hex_ok := Sodium.decode_hex(slice(rest, 0, min(rest.count, 128)),, temp);
    signature: Sodium.Ed25519_Signature;
    if !hex_ok || hex.count != signature.count return "";
    memcpy(signature.data, hex.data, hex.count);
    if !Sodium.verify(signature, digest, public_key) return "";
    // The signature must be for this fingerprint and no other.
    changed := copy_string(digest,, temp);
    changed[0] = cast(u8) (ifx changed[0] == #char "0" then #char "1" else #char "0");
    check(!Sodium.verify(signature, changed, public_key), "the signature verifies a different fingerprint");
    return digest;
}

// The catalog, compressed for the release; it must decompress to the same bytes.
pack_catalog :: (path: string) {
    bytes, ok := read_entire_file(path);
    if !ok fail("cannot read %", path);
    defer free(bytes);
    packed, error := Zstd.compress(bytes, 19);
    defer array_free(packed);
    if error.kind != .NONE fail("zstd: %", Zstd.error_text(error));
    unpacked, unpack_error := Zstd.decompress(packed);
    defer array_free(unpacked);
    check(unpack_error.kind == .NONE && cast(string) unpacked == bytes, "zstd doesn't give the catalog back");
    packed_path := tprint("%.zst", path);
    if !write_entire_file(packed_path, cast(string) packed) fail("cannot write %", packed_path);
    print("zstd         % packed the % byte catalog into % bytes: %\n", Zstd.zstd_version(), bytes.count, packed.count, packed_path);
}

main :: () {
    HERE = copy_string(path_strip_filename(get_path_of_running_executable()));
    REPO = repository_above(HERE);
    OUT_DIR = sprint("%out", HERE);
    make_directory_if_it_does_not_exist(OUT_DIR, recursive = true);
    set_ffmpeg_log_level(.ERROR);
    wav_path  := tprint("%/song.wav", OUT_DIR);
    mp4_path  := tprint("%/song.mp4", OUT_DIR);
    opus_path := tprint("%/song.opus", OUT_DIR);
    mid_path  := tprint("%/song.mid", OUT_DIR);
    db_path   := tprint("%/catalog.db", OUT_DIR);

    jit, jit_error := Llvm.llvm_jit_create();
    if jit_error fail("cannot start the JIT: %", jit_error);
    defer Llvm.close(*jit);
    envelope := jit_envelope(*jit);
    major, minor, patch := Llvm.llvm_version();
    print("llvm         % % % JIT: envelope(0.5) = %\n", major, minor, patch, envelope(0.5));
    // x * x * (3 - 2 * x) by hand, at points where a straight line gives other values.
    check(envelope(0) == 0 && envelope(0.25) == 0.15625 && envelope(0.5) == 0.5 && envelope(0.75) == 0.84375 && envelope(1) == 1, "the envelope computed the wrong values");

    melody := compose(envelope);
    defer array_free(melody);
    peak: float32;
    for melody peak = Testkit.max_or_nan(peak, abs(it));
    print("faust        % rendered % samples, peak %\n", Faust.faust_version(), melody.count, peak);
    check(is_at_least(peak, 0.2), "the melody is silent");
    start := 0;
    for MELODY {
        count := cast(int) (it.beats * SECONDS_PER_BEAT * RATE);
        hz := Testkit.signal_dominant_frequency(array_view(melody, start, count), RATE);
        check(is_below(abs(hz - key_hz(MELODY_KEYS[it_index])), 0.5), "note % plays at % Hz, not %", it_index, hz, key_hz(MELODY_KEYS[it_index]));
        start += count;
    }
    write_score(mid_path);

    song := add_narration(melody);
    defer array_free(song);
    normalize_loudness(song);

    write_error := Sherpa.write_wave(wav_path, song, RATE);
    if write_error fail("cannot write %: %", wav_path, write_error);
    wave, wave_error := Sherpa.read_wave(wav_path);
    if wave_error fail("cannot read %: %", wav_path, wave_error);
    check(wave.samples.count == song.count, "the WAV has % samples, not %", wave.samples.count, song.count);
    Sherpa.close(*wave);
    print("sherpa-onnx  % wrote %\n", Sherpa.sherpa_version(), wav_path);
    check_wav(wav_path, song);
    cd_copy(song, tprint("%/song-44k.wav", OUT_DIR));
    preview(song);

    make_title();
    defer array_free(title_mask.pixels);
    frames := publish_video(mp4_path, song);
    decoded := decode_video_count(mp4_path);
    print("ffmpeg       % wrote %: % video frames, % audio samples\n", ffmpeg_version(), mp4_path, decoded.video_frames_seen, decoded.audio_samples_seen);
    check(decoded.video_frames_seen == frames, "decoded % video frames, wrote %", decoded.video_frames_seen, frames);
    expected := frames * RATE / FPS;
    check(abs(decoded.audio_samples_seen - expected) <= 2048, "decoded % audio samples, expected about %", decoded.audio_samples_seen, expected);
    contrast := title_contrast(mp4_path);
    print("font         % drew the title; in the decoded video it is % levels brighter than behind it\n", Font.font_version(), formatFloat(contrast, trailing_width = 0));
    check(is_at_least(contrast, 100), "the title is lost in the video: only % levels brighter", contrast);
    mean, worst, elsewhere := waveform_contrast(mp4_path, song);
    print("ffmpeg       the waveform is % levels brighter than the rest of the decoded picture, and at least % in every frame; % where a later moment's would be\n",
          formatFloat(mean, trailing_width = 1), formatFloat(worst, trailing_width = 1), formatFloat(elsewhere, trailing_width = 1));
    check(is_above(mean, 90) && is_above(worst, 40) && is_below(elsewhere, 30), "the waveform isn't in the video, where the mix puts it");

    likeness, backwards := compare_by_sound(song, mp4_path);
    print("chromaprint  % the MP4 sounds % alike to the mix, and % alike to it played backwards\n", Print.chromaprint_version(), likeness, backwards);
    check(is_at_least(likeness, 0.8) && is_below(backwards, likeness), "the encoded audio no longer sounds like the mix");

    opus_error := Opus.write_ogg_opus(opus_path, song, RATE, 1);
    if opus_error.kind fail("cannot write %: %", opus_path, Opus.error_text(opus_error));
    heard := decode_audio(opus_path);
    defer array_free(heard);
    // Ogg Opus is sample-exact in length and position (RFC 7845), so FFmpeg's decoding lines up with the mix.
    lag := Testkit.signal_delay(song, heard, 40);
    level := Testkit.signal_rms(heard) / Testkit.signal_rms(song);
    print("opus         % wrote %; FFmpeg decodes it to the mix (correlation %, % samples late, level %)\n", Opus.opus_version(), opus_path, formatFloat(lag.correlation, trailing_width = 4), lag.samples, formatFloat(level, trailing_width = 3));
    check(heard.count == song.count && lag.samples == 0 && is_above(lag.correlation, 0.95) && is_below(abs(level - 1), 0.1), "the Opus file isn't the mix: % samples, % late, correlation %, level %", heard.count, lag.samples, lag.correlation, level);
    // Ogg Opus keeps the exact length (RFC 7845), to the millisecond; the MP4 holds whole video frames.
    song_ms := song.count * 1000 / RATE;
    opus_ms := tag(opus_path, song);
    mp4_ms := tag(mp4_path, song);
    print("taglib       tagged both files \"%\" by jai-libs; they last % ms (Opus) and % ms (MP4), the mix % ms\n", TITLE, opus_ms, mp4_ms, song_ms);
    check(abs(opus_ms - song_ms) <= 1, "the Opus file lasts % ms, not %", opus_ms, song_ms);
    video_ms := frames * 1000 / FPS;
    check(mp4_ms >= video_ms - 1 && mp4_ms <= song_ms + 1, "the MP4 lasts % ms, not between % and %", mp4_ms, video_ms, song_ms);

    pair := Sodium.generate_key_pair(Sodium.Ed25519_Key_Pair);
    mp4_digest := sign_release(mp4_path, pair);
    opus_digest := sign_release(opus_path, pair);
    check(mp4_digest != opus_digest && verify_release(mp4_path, pair.public_key) == mp4_digest, "song.mp4.sig isn't for song.mp4");
    check(verify_release(opus_path, pair.public_key) == opus_digest, "song.opus.sig isn't for song.opus");
    print("blake3       % % song.mp4\n", Blake3.blake3_version(), mp4_digest);
    print("blake3       % % song.opus\n", Blake3.blake3_version(), opus_digest);
    print("sodium       signed both fingerprints with Ed25519, and they verify against the files: %, %\n", tprint("%.sig", mp4_path), tprint("%.sig", opus_path));

    catalog(db_path, mp4_digest, opus_digest, frames);
    pack_catalog(db_path);

    args := get_command_line_arguments();
    models := environment_variable("SHERPA_ONNX_MODELS");
    if args.count > 1 models = args[1];
    if !models models = tprint("%bindings/sherpa-onnx/models", REPO);
    speak_and_listen(models);

    print("done: see % for the video, the audio, the score, the signatures and the catalog\n", OUT_DIR);
    for skips print("skipped: %\n", it);
    print("demo: % checks passed, % skipped\n", checks, skips.count);
}
