// Generates two seconds of a 440 Hz sine with Faust's standard library and writes it to sine.wav next to the working
// directory, as 16-bit mono PCM. The WAV writing is plain Jai.
#import "Basic";
#import "File";
#import "Math";
#import "faust";

SAMPLE_RATE :: 48000;
SECONDS :: 2;

main :: () {
    dsp, error := compile_dsp(#string END
        import("stdfaust.lib");
        process = os.osc(440) * 0.5;
    END, sample_rate = SAMPLE_RATE);
    if error {
        print("compile error: %\n", error);
        exit(1);
    }
    defer destroy(*dsp);

    frames := SAMPLE_RATE * SECONDS;
    channels := render(*dsp, frames);
    defer free_channels(channels);

    path := "sine.wav";
    if !write_wav(path, channels[0], SAMPLE_RATE) {
        print("cannot write %\n", path);
        exit(1);
    }

    // Compare with a sine Jai computes: this is what the file should hold.
    worst: float64;
    for sample, n: channels[0] {
        expected := 0.5 * sin(TAU64 * 440.0 * cast(float64) n / SAMPLE_RATE);
        worst = max(worst, abs(cast(float64) sample - expected));
    }
    print("wrote % samples to %; largest difference from Jai's sin: %\n", frames, path, worst);
}

write_wav :: (path: string, samples: [] float32, sample_rate: int) -> bool {
    Header :: struct {
        riff: [4] u8 = .[#char "R", #char "I", #char "F", #char "F"];
        file_size: u32;
        wave: [4] u8 = .[#char "W", #char "A", #char "V", #char "E"];
        fmt: [4] u8 = .[#char "f", #char "m", #char "t", #char " "];
        fmt_size: u32 = 16;
        format: u16 = 1; // PCM
        channels: u16 = 1;
        sample_rate: u32;
        byte_rate: u32;
        block_align: u16 = 2;
        bits: u16 = 16;
        data: [4] u8 = .[#char "d", #char "a", #char "t", #char "a"];
        data_size: u32;
    }
    #assert size_of(Header) == 44;

    header: Header;
    header.data_size = cast(u32) (samples.count * 2);
    header.file_size = header.data_size + 36;
    header.sample_rate = cast(u32) sample_rate;
    header.byte_rate = cast(u32) (sample_rate * 2);

    pcm := NewArray(samples.count, s16);
    defer array_free(pcm);
    for samples {
        clamped := clamp(it, -1.0, 1.0);
        pcm[it_index] = cast(s16) (clamped * 32767.0);
    }

    file, opened := file_open(path, for_writing = true);
    if !opened return false;
    defer file_close(*file);
    if !file_write(*file, *header, size_of(Header)) return false;
    return file_write(*file, pcm.data, pcm.count * size_of(s16));
}
