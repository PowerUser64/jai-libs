// Plays a 440 Hz tone on the audio device for a second, fading out. Without a device, it renders the same on the null
// driver and reports the level, so it never fails for lack of sound hardware.
//   jaic examples/play_tone.jai -import_dir . -exe examples/play_tone.bin && ./examples/play_tone.bin
#import "Basic";
#import "Math";
#import "soloud";

main :: () {
    engine: Soloud;
    is_null, err := init_or_null(*engine);
    if err.code {
        print("cannot start the engine: %\n", err.message);
        exit(1);
    }
    defer deinit(*engine);
    print("Using %\n", backend_name(engine));

    RATE :: 44100;
    samples := NewArray(RATE, float32);
    defer array_free(samples);
    for * samples it.* = 0.5 * sin(cast(float32) (TAU64 * 440 * cast(float64) it_index / RATE));
    tone, tone_err := wav_from_samples(samples, RATE);
    if tone_err.code {
        print("cannot load the tone: %\n", tone_err.message);
        exit(1);
    }
    defer destroy(tone);

    voice := play(engine, tone);
    fade_volume(voice, 0, 1);

    if is_null {
        print("No audio device, so rendering it instead.\n");
        out := render_until_finished(engine, max_seconds = 2);
        defer array_free(out);
        peak: float32;
        for out peak = max(peak, abs(it));
        print("Rendered % frames, peak %\n", out.count / 2, peak);
    } else {
        // With a limit, in case the device never asks for audio: a machine with no one listening can do that.
        waited := 0;
        while is_valid(voice) && waited < 5000 {
            sleep_milliseconds(10);
            waited += 10;
        }
        print("Done.\n");
    }
}
