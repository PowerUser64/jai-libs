// A real-time style loop: audio arrives in small blocks, goes out through fixed buffers with nothing allocated per
// block, and the playback speed glides from normal to half speed and back, as a varispeed control would do.
#import "Basic";
#import "Math";
#import "soxr";

RATE :: 48000;
BLOCK :: 256; // frames per callback

main :: () {
    // Ratios of input frames to output frames: 1 is normal speed, 0.5 half speed. Allow up to 2.
    r, error := open_variable_resampler(max_io_ratio = 2, channels = 2);
    defer close(*r);
    if error {
        print("%\n", error);
        exit(1);
    }

    // The source: a stereo 440 Hz tone, made a block at a time.
    source: [BLOCK * 2] float32;
    output: [BLOCK * 2] float32;
    phase: float64;
    frames_in, frames_out := 0, 0;
    peak: float32;

    blocks_per_second := RATE / BLOCK;
    for block: 0..blocks_per_second * 3 - 1 {
        // A second at normal speed, a second gliding to half speed, then a second gliding back.
        if block == blocks_per_second error = set_io_ratio(*r, 0.5, glide_frames = RATE);
        if block == blocks_per_second * 2 error = set_io_ratio(*r, 1, glide_frames = RATE);
        if error {
            print("%\n", error);
            exit(1);
        }

        for f: 0..BLOCK - 1 {
            value := cast(float32) (0.5 * sin(phase));
            phase += TAU64 * 440 / RATE;
            source[f * 2] = value;
            source[f * 2 + 1] = value;
        }

        // Feed the block, taking output a buffer at a time until soxr has used it all.
        rest: [] float32 = source;
        while true {
            written, used, error := process(*r, rest, output);
            if error {
                print("%\n", error);
                exit(1);
            }
            for written peak = max(peak, abs(it));
            frames_out += written.count / 2;
            rest.data += used;
            rest.count -= used;
            if !rest.count && written.count < output.count break;
        }
        frames_in += BLOCK;
    }

    print("% frames in, % frames out with %, peak %\n", frames_in, frames_out, engine(r), peak);
    // Each glide lasts 48000 output frames, taking 36000 input frames at an average ratio of 0.75. So: 48000 out for
    // the first second; 48000 + 24000 for the second, whose last 12000 input frames play at half speed; and
    // 48000 + 12000 for the third. 180000 in all, less the few hundred soxr still holds.
    if abs(frames_out - 180000) > 1000 || peak < 0.49 || peak > 0.51 exit(1);
}
