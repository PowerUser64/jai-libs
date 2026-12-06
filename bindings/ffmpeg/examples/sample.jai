// Shared by the examples: writes a short test clip, so that they all run without any media to hand. Not an example itself.
// A moving color gradient as MPEG-4 video, with a rising tone as AAC audio.
write_sample_clip :: (path: string, seconds := 2) -> Ffmpeg_Error {
    WIDTH :: 320;
    HEIGHT :: 240;
    FPS :: 25;
    RATE :: 48000;

    writer, err := create_media(path);
    if err.kind return err;
    defer close(*writer);

    video, video_error := add_video_stream(*writer, .{ codec = .MPEG4, width = WIDTH, height = HEIGHT, frame_rate = .{ num = FPS, den = 1 }, bit_rate = 1000000 });
    if video_error.kind return video_error;
    audio, audio_error := add_audio_stream(*writer, .{ codec = .AAC, sample_rate = RATE, channels = 2, bit_rate = 128000 });
    if audio_error.kind return audio_error;

    err = begin_writing(*writer);
    if err.kind return err;

    picture, picture_error := alloc_video_frame(WIDTH, HEIGHT, .RGB24);
    if picture_error.kind return picture_error;
    defer close(*picture);
    sound, sound_error := alloc_audio_frame(RATE / FPS, RATE, 2, .FLT);
    if sound_error.kind return sound_error;
    defer close(*sound);

    phase: float64;
    for n: 0..seconds * FPS - 1 {
        err = make_writable(picture);
        if err.kind return err;
        plane := video_plane(picture, 0);
        for y: 0..HEIGHT - 1 {
            row := plane_row(plane, y);
            for x: 0..WIDTH - 1 {
                row[x * 3] = cast,no_check(u8) (x + n * 4);
                row[x * 3 + 1] = cast,no_check(u8) (y + n * 2);
                row[x * 3 + 2] = cast,no_check(u8) (x + y);
            }
        }
        picture.pts = n;
        // write_frame converts RGB to the encoder's YUV.
        err = write_frame(*writer, video, picture);
        if err.kind return err;

        err = make_writable(sound);
        if err.kind return err;
        samples := audio_samples(sound, float32);
        frequency := 220.0 + 220.0 * n / (seconds * FPS);
        for i: 0..sound.nb_samples - 1 {
            phase += TAU64 * frequency / RATE;
            samples[i * 2] = cast(float32) (0.3 * sin(phase));
            samples[i * 2 + 1] = samples[i * 2];
        }
        // ...and packed float to AAC's planar float, in AAC's frame size.
        err = write_frame(*writer, audio, sound);
        if err.kind return err;
    }
    return finish_writing(*writer);
}

#scope_file
#import "Math";
