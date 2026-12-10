// Makes a short coin sound and checks it, silently, on the null driver. With --play it plays the sound on the real
// audio device instead, falling back to the null driver when there isn't one.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin [--play]
#import "Basic";
#import "Math";
#import "soloud";

main :: () {
    play_aloud := false;
    for get_command_line_arguments() {
        if it_index == 0 continue;
        if it == "--play" play_aloud = true;
        else {
            print("usage: hello [--play]\n");
            exit(2);
        }
    }

    coin, coin_err := make_sfxr(.COIN, seed = 3);
    if coin_err.kind {
        print("cannot make the sound: %\n", coin_err.message);
        exit(1);
    }
    defer close(*coin);

    if play_aloud {
        engine: Soloud;
        is_null, err := init_or_null(*engine);
        if err.kind {
            print("cannot start the engine: %\n", err.message);
            exit(1);
        }
        defer close(*engine);
        if is_null print("No audio device: falling back to the null driver, so you will hear nothing.\n");
        print("Using % at % Hz, % channels, SoLoud %\n", backend_name(engine), backend_sample_rate(engine), backend_channels(engine), soloud_version());
        voice := play(engine, coin);
        if is_null {
            samples := render_until_finished(engine, max_seconds = 5);
            defer array_free(samples);
            print("Rendered % frames\n", samples.count / 2);
        } else {
            // With a limit, in case the device never asks for audio: a machine with no one listening can do that.
            waited := 0;
            while is_valid(voice) && waited < 5000 {
                sleep_milliseconds(10);
                waited += 10;
            }
            print("Played it.\n");
        }
        return;
    }

    // The null driver plays nothing: the program mixes the sound itself. Hard clipping and no post-clip scaling, so
    // the mix is plain arithmetic on the sound's samples.
    render_coin :: (coin: Sfxr, volume: float32) -> [] float32 {
        engine: Soloud;
        err := init(*engine, .NULL_DRIVER, cast(Soloud_Flags) 0);
        if err.kind {
            print("cannot start the engine: %\n", err.message);
            exit(1);
        }
        defer close(*engine);
        set_post_clip_scaler(engine, 1);
        play(engine, coin, volume = volume);
        return render_until_finished(engine, max_seconds = 5);
    }
    full := render_coin(coin, 1);
    half := render_coin(coin, 0.5);
    defer { array_free(full); array_free(half); }

    frames := full.count / 2;
    seconds := cast(float64) frames / 44100;
    peak: float32;
    for full peak = max(peak, abs(it));
    print("Mixed % frames (% s) on the null driver, SoLoud %, peak %\n", frames, formatFloat(seconds, trailing_width = 3), soloud_version(), peak);

    // What has to hold. The coin is a mono sound played at the centre, so both channels get the same samples; at half
    // the volume every sample is half; it ends on its own, well inside the 5 s limit; and it isn't silent.
    failures: [..] string;
    if !(seconds > 0.05 && seconds < 2) array_add(*failures, tprint("the coin should last between 0.05 and 2 s, not %", seconds));
    if !(peak > 0.05 && peak <= 1) array_add(*failures, tprint("the peak should be between 0.05 and 1, not %", peak));
    if half.count != full.count {
        array_add(*failures, tprint("half the volume gave % samples, not %", half.count, full.count));
    } else {
        for i: 0..frames - 1 {
            if full[i * 2] != full[i * 2 + 1] {
                array_add(*failures, tprint("frame % differs between left (%) and right (%)", i, full[i * 2], full[i * 2 + 1]));
                break;
            }
        }
        for full {
            if abs(half[it_index] - it * 0.5) > 1.0e-6 {
                array_add(*failures, tprint("sample % at half volume is %, not % / 2", it_index, half[it_index], it));
                break;
            }
        }
    }
    for failures print("FAILED: %\n", it);
    if failures.count exit(1);
    print("Left equals right, and half the volume halves every sample.\n");
}
