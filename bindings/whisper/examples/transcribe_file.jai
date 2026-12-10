// Transcribes a WAV file (16-bit PCM, 16 kHz, mono) and prints the segments with their times, as whisper-cli does.
//   jaic examples/transcribe_file.jai -import_dir .. -exe examples/transcribe_file.bin
//   examples/transcribe_file.bin models/ggml-tiny.en.bin models/jfk.wav [beam]
// tools/fetch_model.jai gets both files.
#import "Basic";
#import "File";
#import "Wav_File";
#import "ggml";
#import "whisper";

main :: () {
    args := get_command_line_arguments();
    if args.count < 3 { print("usage: % model.bin audio.wav [beam]\n", args[0]); exit(2); }
    set_ggml_log_level(.WARN);

    bytes, ok := read_entire_file(args[2]);
    if !ok { print("can't read %\n", args[2]); exit(1); }
    format, data, valid := get_wav_header(bytes);
    if !valid || format.wBitsPerSample != 16 || format.nChannels != 1 || format.nSamplesPerSec != 16000 {
        print("% isn't 16-bit PCM at 16 kHz, mono\n", args[2]);
        exit(1);
    }
    samples := NewArray(data.count / 2, float32);
    for 0..samples.count - 1 samples[it] = cast(float32) (cast(*s16) data.data)[it] / 32768.0;

    whisper, error := open_whisper(args[1]);
    defer close(*whisper);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    options: Transcribe_Options;
    if args.count > 3 && args[3] == "beam" options.strategy = .BEAM_SEARCH;
    last := -1;
    transcript:, error = transcribe(*whisper, samples, options, *last,
        on_progress = (last: *int, percent: int) {
            if percent / 10 != last.* / 10 print("... %\%\n", percent);
            last.* = percent;
        });
    defer free_transcript(*transcript);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    for transcript.segments print("[% --> %] %\n", time(it.start_ms), time(it.end_ms), it.text);
}

time :: (ms: int) -> string {
    return tprint("%:%:%.%", formatInt(ms / 3600000, minimum_digits = 2), formatInt(ms / 60000 % 60, minimum_digits = 2),
                  formatInt(ms / 1000 % 60, minimum_digits = 2), formatInt(ms % 1000, minimum_digits = 3));
}
