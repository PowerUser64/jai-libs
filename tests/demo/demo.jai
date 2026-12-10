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
//     BLAKE3       fingerprints the published file
//     sodium       signs the fingerprint with Ed25519
//     SQLite       catalogs the notes and the file, and answers questions about them
//     zstd         compresses the catalog for the release
//
// Not here, as they don't serve this job: box2d, tree-sitter, git2, onnxruntime (sherpa-onnx carries its own), rnnoise
// (nothing here is noisy), llama, and the libraries for building plugins (audio-plugin, clap, vst3, lv2, audio-unit) and
// tests (testkit, realtime, dsp). tests/integration/all_bindings.jai links and checks every binding and library in one
// program.
//
// Build and run it from the repo root with `jaic build.jai -interp -- demo`. It writes to out/ beside the program
// (tests/demo/out/), and runs from any folder. To include speech, pass the models folder, or set SHERPA_ONNX_MODELS to
// it (`tools/fetch_model.jai` in bindings/sherpa-onnx downloads them):
//     tests/demo/demo.bin bindings/sherpa-onnx/models
// whisper also needs its model, in bindings/whisper/models or WHISPER_MODELS (`tools/fetch_model.jai` there).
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
#import "ffmpeg"; // imported plainly: `for frame: audio_frames(*media)` needs it

RATE :: 48000;
FPS  :: 25;
WIDTH  :: 480;
HEIGHT :: 180;
TITLE  :: "A Tune, Made in Jai";   // it has kerned pairs, so the two shapers below must agree on kerning
LOUDNESS_TARGET :: -18.0;   // LUFS

// The folder holding this program, ending in a slash, and the repository two folders up, as build.jai places it.
HERE: string;
REPO: string;
OUT_DIR: string;

Note :: struct { name: string; hz: float32; beats: int; }

MELODY :: Note.[
    .{"A4", 440.00, 1}, .{"C5", 523.25, 1}, .{"E5", 659.25, 1}, .{"A5", 880.00, 1},
    .{"G5", 783.99, 1}, .{"E5", 659.25, 1}, .{"D5", 587.33, 1}, .{"E5", 659.25, 3},
];
SECONDS_PER_BEAT :: 0.35;
NARRATION :: "A tune, made in Jai.";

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
    speech, speech_error := Soloud.make_soloud_speech(NARRATION);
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
    heard := Sherpa.transcribe(recognizer, spoken.samples, spoken.sample_rate);
    print("sherpa-onnx  said \"%\", heard \"%\"\n", SENTENCE, heard);
    if to_lower_copy(heard,, temp) != SENTENCE fail("sherpa-onnx didn't hear \"%\"", SENTENCE);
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
        if Midi.note_name(key) != it.name fail("% Hz is MIDI key %, %, not %", it.hz, key, Midi.note_name(key), it.name);
        Midi.add_note(track, tick, it.beats * 480, 0, key, 100);
        tick += it.beats * 480;
    }
    error := Midi.save_smf(smf, path);
    if error.kind != .NONE fail("cannot write %: %", path, Midi.error_text(error));
    back, read_error := Midi.load_smf(path);
    defer Midi.free_smf(*back);
    if read_error.kind != .NONE fail("cannot read %: %", path, Midi.error_text(read_error));
    notes := 0;
    for back.tracks[0].events if it.kind == .MIDI && Midi.is_note_on(it.message) notes += 1;
    if notes != MELODY.count fail("% has % notes, not %", path, notes, MELODY.count);
    print("midi         % % notes, named from their pitches, written to %\n", Midi.midi_version(), notes, path);
}

// Sets the mix to LOUDNESS_TARGET. Loudness scales with gain, so measuring again must give the target.
normalize_loudness :: (song: [] float32) {
    before, error := Loudness.measure_loudness(song, channels = 1, sample_rate = RATE);
    if error.kind != .NONE fail("cannot measure the mix's loudness: %", Loudness.error_text(error));
    gain := cast(float32) pow(10.0, (LOUDNESS_TARGET - before.integrated) / 20);
    for * song it.* *= gain;
    after, after_error := Loudness.measure_loudness(song, channels = 1, sample_rate = RATE);
    if after_error.kind != .NONE || abs(after.integrated - LOUDNESS_TARGET) > 0.05 fail("the mix measures % LUFS, not %", after.integrated, LOUDNESS_TARGET);
    if after.sample_peak > 1 fail("setting the loudness would clip: peak %", after.sample_peak);
    print("ebur128      the mix was % LUFS; now % LUFS, peak % dBFS\n", formatFloat(before.integrated, trailing_width = 1), formatFloat(after.integrated, trailing_width = 1), formatFloat(20 * log(after.sample_peak) / log(10.0), trailing_width = 1));
}

// miniaudio, an independent WAV reader, gets the mix back from sherpa-onnx's 16-bit file: its s16 to float is x / 32768,
// and sherpa-onnx's float to s16 truncates x * 32767, so within 2 steps of 16 bits.
check_wav :: (path: string, song: [] float32) {
    decoded, error := Audio.decode_audio_file(path);
    defer Audio.free_decoded_audio(*decoded);
    if error.kind != .NONE fail("miniaudio cannot read %: %", path, Audio.error_text(error));
    if decoded.frames != song.count || decoded.channels != 1 || decoded.sample_rate != RATE fail("miniaudio read % frames of % channels at %", decoded.frames, decoded.channels, decoded.sample_rate);
    worst: float64;
    for decoded.samples worst = max(worst, abs(it - song[it_index]));
    if worst > 2.0 / 32768 fail("the WAV differs from the mix by %", worst);
    print("miniaudio    % read % back: % frames, within % of 16 bits\n", Audio.miniaudio_version(), path, decoded.frames, formatFloat(worst * 32768, trailing_width = 2));
}

Preview :: struct {
    samples: [] float32;
    position: s64;      // written by miniaudio's audio thread
}

preview_period :: (p: *Preview, output: [] float, input: [] float, frames: int) {
    for * output {
        it.* = ifx p.position < p.samples.count then p.samples[p.position] else 0;
        p.position += 1;
    }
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
    if p.position < RATE || elapsed < 0.9 fail("the null device played % samples in % s", p.position, elapsed);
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
    if own.width != layout.width || own.glyphs.count != layout.glyphs.count fail("kbtextshape's title is % wide, the font library's %", layout.width, own.width);

    cache := Font.make_glyph_cache(face);
    defer Font.free_glyph_cache(*cache);
    title_mask.width = WIDTH;
    title_mask.height = TITLE_HEIGHT;
    title_mask.pixels = NewArray(WIDTH * TITLE_HEIGHT, u8);
    Font.draw_layout(*cache, *layout, *title_mask, 8, 4 + cast(int) (layout.ascender / 64));
    ink := 0;
    for title_mask.pixels if it > 128 ink += 1;
    if ink < 100 fail("the title has only % inked pixels", ink);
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
    if error.kind != .NONE || tags_error.kind != .NONE || tags.title != TITLE || tags.artist != "jai-libs" fail("% doesn't keep its tags: \"%\" by \"%\"", path, tags.title, tags.artist);
    properties, properties_error := Tags.audio_properties(file);
    if properties_error.kind != .NONE fail("taglib cannot read %'s length", path);
    return properties.length_ms;
}

// A CD-rate copy of the mix, resampled by soxr. Resampling keeps the loudness, as ebur128 measures it.
cd_copy :: (song: [] float32, path: string) {
    CD_RATE :: 44100;
    cd, error := Soxr.resample(song, RATE, CD_RATE);
    defer array_free(cd);
    // All of it, rounded to the nearest whole sample at the new rate.
    if error || cd.count != (song.count * CD_RATE + RATE / 2) / RATE fail("soxr made % samples from %: %", cd.count, song.count, error);
    summary, loudness_error := Loudness.measure_loudness(cd, channels = 1, sample_rate = CD_RATE);
    if loudness_error.kind != .NONE || abs(summary.integrated - LOUDNESS_TARGET) > 0.1 fail("the 44.1 kHz copy measures % LUFS, not %", summary.integrated, LOUDNESS_TARGET);
    write_error := Sherpa.write_wave(path, cd, CD_RATE);
    if write_error fail("cannot write %: %", path, write_error);
    print("soxr         % resampled the mix to 44.1 kHz, still % LUFS: %\n", Soxr.soxr_version(), formatFloat(summary.integrated, trailing_width = 2), path);
}

// Only with whisper's model: whisper transcribes what sherpa-onnx's voice said, at its 16 kHz (by soxr if need be).
captions :: (spoken: [] float32, rate: int, sentence: string) {
    folder := environment_variable("WHISPER_MODELS");
    if !folder folder = tprint("%bindings/whisper/models", REPO);
    model := tprint("%/ggml-tiny.en.bin", folder);
    if !file_exists(model) {
        print("whisper      no model in %, so no captions\n", folder);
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
    if builder_to_string(*words,, temp) != sentence fail("whisper didn't hear \"%\"", sentence);
}

// Signs the release's fingerprint with a new Ed25519 key, and checks the signature against it and a changed fingerprint.
sign_release :: (digest: string, path: string) {
    pair := Sodium.generate_key_pair(Sodium.Ed25519_Key_Pair);
    signature := Sodium.sign(digest, pair.secret_key);
    if !Sodium.verify(signature, digest, pair.public_key) fail("the signature doesn't verify");
    changed := copy_string(digest,, temp);
    changed[0] = ifx changed[0] == #char "0" then #char "1" else #char "0";
    if Sodium.verify(signature, changed, pair.public_key) fail("the signature verifies a different fingerprint");
    text := tprint("blake3 %\ned25519 signature %\npublic key %\n", digest, Sodium.encode_hex(signature,, temp), Sodium.encode_hex(pair.public_key,, temp));
    if !write_entire_file(path, text) fail("cannot write %", path);
    print("sodium       signed the fingerprint with Ed25519: %\n", path);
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
    if unpack_error.kind != .NONE || cast(string) unpacked != bytes fail("zstd doesn't give the catalog back");
    packed_path := tprint("%.zst", path);
    if !write_entire_file(packed_path, cast(string) packed) fail("cannot write %", packed_path);
    print("zstd         % packed the % byte catalog into % bytes: %\n", Zstd.zstd_version(), bytes.count, packed.count, packed_path);
}

main :: () {
    HERE = copy_string(path_strip_filename(get_path_of_running_executable()));
    REPO = sprint("%../../", HERE);
    OUT_DIR = sprint("%out", HERE);
    make_directory_if_it_does_not_exist(OUT_DIR, recursive = true);
    set_ffmpeg_log_level(.ERROR);
    wav_path  := tprint("%/song.wav", OUT_DIR);
    mp4_path  := tprint("%/song.mp4", OUT_DIR);
    opus_path := tprint("%/song.opus", OUT_DIR);
    mid_path  := tprint("%/song.mid", OUT_DIR);
    db_path   := tprint("%/catalog.db", OUT_DIR);
    sig_path  := tprint("%/song.mp4.sig", OUT_DIR);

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
    write_score(mid_path);

    song := add_narration(melody);
    defer array_free(song);
    if song.count < melody.count fail("the mix has % samples, fewer than the % in the melody", song.count, melody.count);
    difference: float32;
    for melody difference = max(difference, abs(song[it_index] - it * 0.5));
    print("soloud       mixed % samples offline; speech moved the mix by up to %\n", song.count, difference);
    if difference < 0.01 fail("the speech is not in the mix");
    normalize_loudness(song);

    write_error := Sherpa.write_wave(wav_path, song, RATE);
    if write_error fail("cannot write %: %", wav_path, write_error);
    wave, wave_error := Sherpa.read_wave(wav_path);
    if wave_error fail("cannot read %: %", wav_path, wave_error);
    if wave.samples.count != song.count fail("the WAV has % samples, not %", wave.samples.count, song.count);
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
    if decoded.video_frames_seen != frames fail("decoded % video frames, wrote %", decoded.video_frames_seen, frames);
    expected := frames * RATE / FPS;
    if abs(decoded.audio_samples_seen - expected) > 2048 fail("decoded % audio samples, expected about %", decoded.audio_samples_seen, expected);
    contrast := title_contrast(mp4_path);
    print("font         % drew the title; in the decoded video it is % levels brighter than behind it\n", Font.font_version(), formatFloat(contrast, trailing_width = 0));
    if contrast < 100 fail("the title is lost in the video: only % levels brighter", contrast);

    likeness, backwards := compare_by_sound(song, mp4_path);
    print("chromaprint  % the MP4 sounds % alike to the mix, and % alike to it played backwards\n", Print.chromaprint_version(), likeness, backwards);
    if likeness < 0.8 || backwards >= likeness fail("the encoded audio no longer sounds like the mix");

    opus_error := Opus.write_ogg_opus(opus_path, song, RATE, 1);
    if opus_error.kind fail("cannot write %: %", opus_path, Opus.error_text(opus_error));
    print("opus         % wrote %\n", Opus.opus_version(), opus_path);
    // Ogg Opus keeps the exact length (RFC 7845), to the millisecond; the MP4 holds whole video frames.
    song_ms := song.count * 1000 / RATE;
    opus_ms := tag(opus_path, song);
    mp4_ms := tag(mp4_path, song);
    print("taglib       tagged both files \"%\" by jai-libs; they last % ms (Opus) and % ms (MP4), the mix % ms\n", TITLE, opus_ms, mp4_ms, song_ms);
    if abs(opus_ms - song_ms) > 1 fail("the Opus file lasts % ms, not %", opus_ms, song_ms);
    video_ms := frames * 1000 / FPS;
    if mp4_ms < video_ms - 1 || mp4_ms > song_ms + 1 fail("the MP4 lasts % ms, not between % and %", mp4_ms, video_ms, song_ms);

    bytes, read_ok := read_entire_file(mp4_path);
    if !read_ok fail("cannot read %", mp4_path);
    defer free(bytes);
    digest := Blake3.to_hex(Blake3.hash(bytes));
    print("blake3       % %\n", Blake3.blake3_version(), digest);
    sign_release(digest, sig_path);

    catalog(db_path, digest, frames, wav_path);
    pack_catalog(db_path);

    args := get_command_line_arguments();
    models := environment_variable("SHERPA_ONNX_MODELS");
    if args.count > 1 models = args[1];
    if !models models = tprint("%bindings/sherpa-onnx/models", REPO);
    speak_and_listen(models);

    print("done: see % for the video, the audio, the score, the signature and the catalog\n", OUT_DIR);
}
