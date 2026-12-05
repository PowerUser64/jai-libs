// Plays a short sound on the real audio device, or renders it silently on the null driver when there isn't one.
//   jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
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
    if is_null print("No audio device: falling back to the null driver, so you will hear nothing.\n");
    print("Using % at % Hz, % channels, SoLoud %\n", backend_name(engine), backend_sample_rate(engine), backend_channels(engine), soloud_version(engine));

    coin, coin_err := make_sfxr(.COIN, seed = 3);
    if coin_err.code {
        print("cannot make the sound: %\n", coin_err.message);
        exit(1);
    }
    defer destroy(coin);
    voice := play(engine, coin);

    if is_null {
        samples := render_until_finished(engine, max_seconds = 5);
        defer array_free(samples);
        peak: float32;
        for samples peak = max(peak, abs(it));
        print("Rendered % frames, peak %\n", samples.count / 2, peak);
    } else {
        // With a limit, in case the device never asks for audio: a machine with no one listening can do that.
        waited := 0;
        while is_valid(voice) && waited < 5000 {
            sleep_milliseconds(10);
            waited += 10;
        }
        print("Played it.\n");
    }
}
