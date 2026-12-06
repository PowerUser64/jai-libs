// Plays a 440 Hz sine for a second, from a callback on miniaudio's audio thread. By default it plays into the null
// device, which keeps real time and makes no sound, so it runs anywhere (CI has no sound card); pass `out-loud` to
// use the default output device:
//     jaic examples/sine.jai -import_dir .. -exe examples/sine.bin && examples/sine.bin [out-loud]
#import "Basic";
#import "Math";
#import "miniaudio";

Sine :: struct {
    phase: float64;
    step: float64;
    frames: int;
}

play :: (sine: *Sine, output: [] float, input: [] float, frames: int) {
    for f: 0..frames - 1 {
        sample := cast(float) (0.2 * sin(sine.phase));
        sine.phase += sine.step;
        if sine.phase > 2 * PI sine.phase -= 2 * PI;
        output[f * 2] = sample;
        output[f * 2 + 1] = sample;
    }
    sine.frames += frames;
}

main :: () {
    out_loud := false;
    for get_command_line_arguments() if it == "out-loud" out_loud = true;

    audio: Miniaudio_Context;
    error: Miniaudio_Error;
    if out_loud audio, error = open_miniaudio();
    else        audio, error = open_miniaudio(.NULL);
    defer close(*audio);
    if error.kind != .NONE { print("%\n", error_text(error)); exit(1); }

    sine: Sine;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, playback_channels = 2}, *sine, play);
    defer close(*device);
    if device_error.kind != .NONE { print("%\n", error_text(device_error)); exit(1); }
    // The device's own rate, now that it's open: the callback doesn't run until start.
    sine.step = 2 * PI * 440.0 / device.sample_rate;

    print("% on %: % Hz, % channels, periods of % frames\n", device.playback_name, backend_name(device.backend), device.sample_rate, device.playback_channels, device.period_frames);
    if start(*device).kind != .NONE { print("can't start the device\n"); exit(1); }
    sleep_milliseconds(1000);
    stop(*device);
    print("played % frames, % seconds\n", sine.frames, formatFloat(cast(float64) sine.frames / device.sample_rate, trailing_width = 2));
    if sine.frames < device.sample_rate / 2 { print("too few frames\n"); exit(1); }
}
