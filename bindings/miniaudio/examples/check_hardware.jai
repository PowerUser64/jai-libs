// Checks playing and recording on this computer's own devices: plays a quiet tone for a second while it records, and looks for the tone in
// what it recorded. It makes a sound, so it does nothing without `out-loud`. Put the speakers on, not headphones.
//     jaic examples/check_hardware.jai -import_dir .. -exe examples/check_hardware.bin && examples/check_hardware.bin out-loud
//
// The first half second is recorded without the tone, to know how loud the room is at that pitch.
#import "Basic";
#import "Math";
#import "miniaudio";

PITCH :: 880.0;
LEVEL :: 0.05; // about -26 dB
QUIET_S :: 0.5;
TONE_S :: 1.0;

Player :: struct { frame: int; rate: float64; }

play :: (p: *Player, output: [] float, input: [] float, frames: int) {
    channels := output.count / frames;
    for f: 0..frames - 1 {
        at := cast(float64) p.frame / p.rate;
        // Up and down in a twentieth of a second, so that it doesn't click.
        fade := clamp(min(at, TONE_S - at) * 20, 0, 1);
        sample := cast(float) (LEVEL * fade * sin(TAU * PITCH * at));
        for c: 0..channels - 1 output[f * channels + c] = sample;
        p.frame += 1;
    }
}

Recorder :: struct { samples: [] float; frames: int; }

record :: (r: *Recorder, output: [] float, input: [] float, frames: int) {
    for input if r.frames + it_index < r.samples.count r.samples[r.frames + it_index] = it;
    r.frames += frames;
}

// How loud the pitch is in a stretch of the recording.
level_of_pitch :: (samples: [] float, rate: float64) -> float64 {
    re, im: float64;
    for samples {
        angle := TAU * PITCH * it_index / rate;
        re += it * cos(angle);
        im += it * sin(angle);
    }
    return 2 * sqrt(re * re + im * im) / max(samples.count, 1);
}

fail_with :: (what: string, error: Miniaudio_Error) {
    if error.kind == .NONE return;
    print("%: %\n", what, error_text(error));
    exit(1);
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 || args[1] != "out-loud" {
        print("This plays a quiet tone for a second and records it. Run it with: out-loud\n");
        return;
    }
    audio, error := open_miniaudio();
    defer close(*audio);
    fail_with("no audio system", error);

    player: Player;
    recorder: Recorder;
    speaker, speaker_error := open_device(*audio, .{kind = .PLAYBACK}, *player, play);
    defer close(*speaker);
    fail_with("the speaker", speaker_error);
    microphone, microphone_error := open_device(*audio, .{kind = .CAPTURE, capture_channels = 1}, *recorder, record);
    defer close(*microphone);
    fail_with("the microphone", microphone_error);
    player.rate = cast(float64) speaker.sample_rate;
    rate := cast(float64) microphone.sample_rate;
    recorder.samples = NewArray(cast(int) (rate * 4), float);
    print("%: playing on \"%\" (% Hz, % frames at a time), recording from \"%\" (% Hz, % frames)\n", backend_name(audio.backend),
        speaker.playback_name, speaker.sample_rate, speaker.period_frames, microphone.capture_name, microphone.sample_rate, microphone.period_frames);

    fail_with("starting the microphone", start(*microphone));
    sleep_milliseconds(cast(s32) (QUIET_S * 1000));
    tone_from := recorder.frames;
    fail_with("starting the speaker", start(*speaker));
    sleep_milliseconds(cast(s32) (TONE_S * 1000 + 300));
    fail_with("stopping the speaker", stop(*speaker));
    fail_with("stopping the microphone", stop(*microphone));

    frames := min(recorder.frames, recorder.samples.count);
    seconds := frames / rate;
    print("played % frames and recorded %, which is % s\n", player.frame, recorder.frames, formatFloat(seconds, trailing_width = 2));
    if player.frame < player.rate * TONE_S * 0.8 || seconds < 1.4 { print("PROBLEM: too few. The devices didn't keep time.\n"); exit(1); }

    // The loudest tenth of a second after the tone began, against the loudest before.
    size := cast(int) (rate / 10);
    quiet, loud: float64;
    at := 0;
    while at + size <= frames {
        level := level_of_pitch(array_view(recorder.samples, at, size), rate);
        if at + size <= tone_from quiet = max(quiet, level); else loud = max(loud, level);
        at += size;
    }
    print("at % Hz: % before the tone, and % during it\n", PITCH, formatFloat(quiet, trailing_width = 6, zero_removal = .NO), formatFloat(loud, trailing_width = 6, zero_removal = .NO));
    if loud > 4 * quiet && loud > 0.0001 print("OK: the tone was played and recorded\n");
    else {
        print("NOT HEARD by \"%\". If you heard the tone yourself, that's most likely not the microphone you meant: choose another\n", microphone.capture_name);
        print("default input in the system's sound settings. It can also be muted or far away. If you heard nothing, it's the speaker, \"%\".\n", speaker.playback_name);
    }
}
