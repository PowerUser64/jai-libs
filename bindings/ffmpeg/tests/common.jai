// Shared by the test files: synthetic media with known values, and temporary paths. Nothing here reads committed media.

WIDTH :: 64;
HEIGHT :: 48;
FRAMES :: 30;

// A path under the binding's target/ folder, which is git-ignored.
temp_path :: (name: string) -> string {
    folder := tprint("%../target/ffmpeg-tests", #filepath);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    return tprint("%/%", folder, name);
}

// The defined value of each plane at (x, y) of frame `n`. Plane 1 and 2 are half size.
luma_at :: (x: int, y: int, n: int) -> u8 {
    return cast,no_check(u8) (x + 2 * y + 3 * n);
}

chroma_u_at :: (x: int, y: int, n: int) -> u8 {
    return cast,no_check(u8) (5 * x + n);
}

chroma_v_at :: (x: int, y: int, n: int) -> u8 {
    return cast,no_check(u8) (7 * y + 2 * n);
}

fill_yuv420 :: (frame: Media_Frame, n: int) {
    C.av_frame_make_writable(frame.raw);
    y_plane, u_plane, v_plane := video_plane(frame, 0), video_plane(frame, 1), video_plane(frame, 2);
    for y: 0..y_plane.height - 1 for x : 0..y_plane.row_bytes - 1 plane_row(y_plane, y)[x] = luma_at(x, y, n);
    for y: 0..u_plane.height - 1 for x : 0..u_plane.row_bytes - 1 {
        plane_row(u_plane, y)[x] = chroma_u_at(x, y, n);
        plane_row(v_plane, y)[x] = chroma_v_at(x, y, n);
    }
}

// Counts the pixels that differ from fill_yuv420's values for frame `n`.
wrong_pixels :: (frame: Media_Frame, n: int) -> int {
    wrong := 0;
    y_plane, u_plane, v_plane := video_plane(frame, 0), video_plane(frame, 1), video_plane(frame, 2);
    for y: 0..y_plane.height - 1 for x : 0..y_plane.row_bytes - 1 if plane_row(y_plane, y)[x] != luma_at(x, y, n) wrong += 1;
    for y: 0..u_plane.height - 1 for x : 0..u_plane.row_bytes - 1 {
        if plane_row(u_plane, y)[x] != chroma_u_at(x, y, n) wrong += 1;
        if plane_row(v_plane, y)[x] != chroma_v_at(x, y, n) wrong += 1;
    }
    return wrong;
}

// Writes FRAMES lossless FFV1 frames of the defined pattern. Returns false, with a test failure, if anything goes wrong.
write_ffv1_file :: (path: string) -> bool {
    writer, err := create_media(path);
    if !expect_equal(err.code, 0, err.message) return false;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, .{ codec = .FFV1, width = WIDTH, height = HEIGHT, pixel_format = .YUV420P, frame_rate = .{ num = 30, den = 1 } });
    if !expect_equal(stream_error.code, 0, stream_error.message) return false;
    err = begin_writing(*writer);
    if !expect_equal(err.code, 0, err.message) return false;
    frame, frame_error := alloc_video_frame(WIDTH, HEIGHT, .YUV420P);
    if !expect_equal(frame_error.code, 0, frame_error.message) return false;
    defer close(*frame);
    frame.pts = MEDIA_NO_TIMESTAMP;
    for n: 0..FRAMES - 1 {
        fill_yuv420(frame, n);
        err = write_frame(*writer, stream, frame);
        if !expect_equal(err.code, 0, err.message) return false;
    }
    err = finish_writing(*writer);
    return expect_equal(err.code, 0, err.message);
}

// Sample n of channel c: a pure 16-bit pattern a codec must keep exactly if it's lossless.
pattern_sample :: (n: int, c: int) -> s16 {
    return cast,no_check(s16) ((n * 37 + c * 1000) % 20011 - 10000);
}

// A sine in [-amplitude, amplitude].
sine_sample :: (n: int, frequency: float64, rate: float64, amplitude: float64) -> float64 {
    return amplitude * sin(TAU64 * frequency * n / rate);
}

// Crossings of zero in a run of samples, for measuring frequency.
zero_crossings :: (samples: [] float32) -> int {
    crossings := 0;
    for 1..samples.count - 1 if (samples[it - 1] < 0) != (samples[it] < 0) crossings += 1;
    return crossings;
}

#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "testkit";
#import "ffmpeg";
C :: #import "ffmpeg/c";
