// Mixes speech and sound effects offline, with no audio device, and writes a stereo 16-bit WAV file.
//   jaic examples/render_to_wav.jai -import_dir .. -exe examples/render_to_wav.bin
//   ./examples/render_to_wav.bin [output.wav]
#import "Basic";
#import "File";
#import "Math";
#import "soloud";

main :: () {
    args := get_command_line_arguments();
    path := ifx args.count > 1 then args[1] else "examples/render_to_wav.wav";

    engine: Soloud;
    err := init(*engine, .NULL_DRIVER, sample_rate = 44100);
    if err.kind die("cannot start the engine", err);
    defer close(*engine);

    speech, speech_err := make_soloud_speech("Rendered offline by Jai, with no audio device.");
    if speech_err.kind die("cannot make the speech", speech_err);
    defer close(*speech);
    coin, coin_err := make_sfxr(.COIN, seed = 3);
    if coin_err.kind die("cannot make the coin", coin_err);
    defer close(*coin);
    laser, laser_err := make_sfxr(.LASER, seed = 5);
    if laser_err.kind die("cannot make the laser", laser_err);
    defer close(*laser);

    // A room around everything, on the whole mix.
    echo, echo_err := make_echo_filter(0.15, 0.3);
    if echo_err.kind die("cannot make the echo", echo_err);
    defer close(*echo);
    set_global_filter(engine, 0, echo);

    play(engine, speech, volume = 2);
    // Effects at set times in the mix, sample-accurately, at the sides.
    left := play(engine, coin, pan = -0.8, volume = 3);
    set_delay_samples(left, 22050);
    right := play(engine, laser, pan = 0.8, volume = 1.5);
    set_delay_samples(right, 66150);

    samples := render_until_finished(engine, max_seconds = 30);
    defer array_free(samples);
    clear_global_filter(engine, 0);

    peak: float32;
    for samples peak = max(peak, abs(it));
    if !write_wav(path, samples, backend_channels(engine), backend_sample_rate(engine)) {
        print("cannot write %\n", path);
        exit(1);
    }
    print("Wrote %: % seconds, peak %\n", path, cast(float32) (samples.count / 2) / 44100, peak);
}

die :: (what: string, err: Soloud_Error) {
    print("%: %\n", what, err.message);
    exit(1);
}

write_wav :: (path: string, samples: [] float32, channels: int, rate: int) -> bool {
    file, ok := file_open(path, for_writing = true);
    if !ok return false;
    defer file_close(*file);

    put :: (file: *File, value: $T) {
        v := value;
        file_write(file, *v, size_of(T));
    }
    data_size := cast(u32) (samples.count * 2);
    file_write(*file, "RIFF".data, 4);
    put(*file, 36 + data_size);
    file_write(*file, "WAVEfmt ".data, 8);
    put(*file, cast(u32) 16);
    put(*file, cast(u16) 1); // PCM
    put(*file, cast(u16) channels);
    put(*file, cast(u32) rate);
    put(*file, cast(u32) (rate * channels * 2));
    put(*file, cast(u16) (channels * 2));
    put(*file, cast(u16) 16);
    file_write(*file, "data".data, 4);
    put(*file, data_size);

    pcm := NewArray(samples.count, s16);
    defer array_free(pcm);
    for samples pcm[it_index] = cast(s16) (clamp(it, -1, 1) * 32767);
    return file_write(*file, pcm.data, data_size);
}
