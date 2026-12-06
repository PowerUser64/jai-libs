// Lists the playback and capture devices of the audio system miniaudio picks here, and of every other backend that
// starts. Plays nothing. Run: jaic examples/list_devices.jai -import_dir .. -exe examples/list_devices.bin
#import "Basic";
#import "miniaudio";

main :: () {
    print("miniaudio %\n", miniaudio_version());
    for backend: Miniaudio_Backend.[.WASAPI, .DSOUND, .WINMM, .COREAUDIO, .PULSEAUDIO, .ALSA, .JACK, .NULL] {
        if !backend_enabled(backend) continue;
        audio, error := open_miniaudio(backend);
        defer close(*audio);
        if error.kind != .NONE { print("\n%: doesn't start here (%)\n", backend_name(backend), error.message); continue; }
        print("\n%:\n", backend_name(audio.backend));
        playback, playback_error := playback_devices(*audio,, temp);
        capture, capture_error := capture_devices(*audio,, temp);
        if playback_error.kind != .NONE print("  playback: %\n", error_text(playback_error));
        if capture_error.kind != .NONE print("  capture: %\n", error_text(capture_error));
        for playback print("  playback  %1%2\n", it.name, ifx it.is_default then "  (default)" else "");
        for capture print("  capture   %1%2\n", it.name, ifx it.is_default then "  (default)" else "");
    }
}
