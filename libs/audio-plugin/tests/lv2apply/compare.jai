// Audio rendered through a plugin's LV2 build by lilv's lv2apply, a host of the LV2 project's own, against the same
// audio through its CLAP build in the test host. For CI, from libs/audio-plugin, after building the examples:
//
//   jaic tests/lv2apply/compare.jai -import_dir .. -import_dir ../../bindings -exe .build/lv2_compare
//   .build/lv2_compare input .build/noise.wav                     # 2 channels of noise at 48 kHz, 32-bit float
//   LV2_PATH=... lv2apply -i .build/noise.wav -o .build/gain.wav -c gain_db -6.0206 <Gain's URI>
//   .build/lv2_compare gain .build/noise.wav .build/gain.wav       # against Gain.clap at -6.0206 dB
//   LV2_PATH=... lv2apply -i .build/noise.wav -o .build/lowpass.wav -c cutoff 2500 <the lowpass's URI>
//   .build/lv2_compare lowpass .build/noise.wav .build/lowpass.wav # against Lowpass.clap at 2500 Hz
//
// Each sample must be the same to within 1e-6: the two builds are one library and one core, so any difference is the
// LV2 adapter's (ports, block splitting, parameter timing) or the host's.
#import "Basic";
#import "File";
#import "String";
#import "Math";
#import "audio-plugin/host";
#load "../helper/near.jai";

FRAMES :: 48000;
RATE :: 48000;

main :: () {
    args := get_command_line_arguments();
    if args.count >= 3 && args[1] == "input" {
        noise: [2] [] float;
        state: u32 = 12345;
        for * noise {
            it.* = NewArray(FRAMES, float);
            // A fixed LCG (Numerical Recipes), so every run has the same input.
            for * s: it.* { state = state * 1664525 + 1013904223; s.* = (cast(float) (state >> 8) / cast(float) (1 << 24)) * 1.6 - 0.8; }
        }
        if !write_entire_file(args[2], float_wav(noise)) { print("can't write %\n", args[2]); exit(1); }
        print("wrote %: % frames of noise, 2 channels\n", args[2], FRAMES);
        return;
    }
    if args.count < 4 { print("usage: lv2_compare input <wav> | gain|lowpass <input wav> <lv2apply's output wav>\n"); exit(2); }
    input, ok := read_float_wav(args[2]);
    if !ok exit(1);
    lv2: [] [] float;
    lv2, ok = read_float_wav(args[3]);
    if !ok exit(1);

    clap_path, plugin_id, param_name, value: string;
    v: float64;
    if args[1] == "gain" { clap_path = "examples/gain/Gain.clap"; plugin_id = "org.jai-libs.audio-plugin.gain"; param_name = "Gain"; v = -6.0206; }
    else { clap_path = "examples/faust_lowpass/Lowpass.clap"; plugin_id = "org.jai-libs.audio-plugin.faust-lowpass"; param_name = "Cutoff"; v = 2500; }
    library, error := open_clap(clap_path);
    if error { print("%\n", error); exit(1); }
    defer close(*library);
    plugin, plugin_error := create_plugin(*library, plugin_id, RATE, 512);
    if plugin_error { print("%\n", plugin_error); exit(1); }
    defer close(*plugin);
    index := find_param(plugin, param_name);
    if index < 0 { print("% has no parameter %\n", clap_path, param_name); exit(1); }
    // The LV2 port is a float, so the CLAP parameter gets the same float.
    set_param(plugin, plugin.params[index].id, cast(float64) cast(float32) v);
    clap: [2] [] float;
    for * clap it.* = NewArray(input[0].count, float);
    at := 0;
    while at < input[0].count {
        n := min(512, input[0].count - at);
        ins: [2] [] float = .[array_view(input[0], at, n), array_view(input[1], at, n)];
        outs: [2] [] float = .[array_view(clap[0], at, n), array_view(clap[1], at, n)];
        if !process(plugin, ins, outs) { print("CLAP processing failed\n"); exit(1); }
        at += n;
    }

    if lv2.count != 2 || lv2[0].count != input[0].count { print("lv2apply wrote % channels of % frames\n", lv2.count, ifx lv2.count then lv2[0].count else 0); exit(1); }
    worst: float64 = 0;
    worst_at := 0;
    rms_in, rms_out: float64 = 0;
    for c: 0..1 for i: 0..input[0].count - 1 {
        e := abs(cast(float64) lv2[c][i] - clap[c][i]);
        if e > worst worst_at = i;
        worst = worse(worst, e);
        rms_in += input[c][i] * cast(float64) input[c][i];
        rms_out += lv2[c][i] * cast(float64) lv2[c][i];
    }
    ratio := sqrt(rms_out / rms_in);
    print("%: % frames, LV2 (lv2apply) against CLAP: largest difference % at frame %; output/input RMS %\n", args[1], input[0].count, worst, worst_at, ratio);
    if !below(worst, 1.0e-6) { print("FAIL: the LV2 and CLAP renders differ\n"); exit(1); }
    // And the effect happened: half the level for the gain; for the lowpass, less than the input, since the noise is white.
    if args[1] == "gain" && !below(abs(ratio - 0.5), 1.0e-4) { print("FAIL: the gain's RMS ratio isn't 0.5\n"); exit(1); }
    if args[1] == "lowpass" && !below(ratio, 0.5) { print("FAIL: the lowpass passed too much\n"); exit(1); }
    print("OK\n");
}

// 32-bit float WAV, format 3, channels interleaved.
float_wav :: (channels: [] [] float) -> string {
    b: String_Builder;
    frames := channels[0].count;
    data_size := frames * channels.count * 4;
    put32 :: (b: *String_Builder, v: u32) { for 0..3 append(b, cast(u8) ((v >> (8 * it)) & 0xFF)); }
    put16 :: (b: *String_Builder, v: u16) { append(b, cast(u8) (v & 0xFF)); append(b, cast(u8) (v >> 8)); }
    append(*b, "RIFF"); put32(*b, cast(u32) (36 + data_size)); append(*b, "WAVE");
    append(*b, "fmt "); put32(*b, 16); put16(*b, 3); put16(*b, cast(u16) channels.count); put32(*b, RATE);
    put32(*b, cast(u32) (RATE * channels.count * 4)); put16(*b, cast(u16) (channels.count * 4)); put16(*b, 32);
    append(*b, "data"); put32(*b, cast(u32) data_size);
    for i: 0..frames - 1 for c: channels { v := c[i]; put32(*b, (cast(*u32) *v).*); }
    return builder_to_string(*b);
}

// A 32-bit float WAV's channels, whatever other chunks it has (libsndfile adds PEAK and fact).
read_float_wav :: (path: string) -> [] [] float, ok: bool {
    bytes, ok := read_entire_file(path);
    if !ok || bytes.count < 12 || slice(bytes, 0, 4) != "RIFF" || slice(bytes, 8, 4) != "WAVE" { print("% isn't a WAV file\n", path); return .[], false; }
    get32 :: (s: string, at: int) -> u32 { v: u32; for 0..3 v |= (cast(u32) s[at + it]) << (8 * it); return v; }
    get16 :: (s: string, at: int) -> u16 { lo := cast(u16) s[at]; hi := (cast(u16) s[at + 1]) << 8; return lo | hi; }
    channels := 0;
    format := 0;
    bits := 0;
    at := 12;
    while at + 8 <= bytes.count {
        id := slice(bytes, at, 4);
        size := cast(int) get32(bytes, at + 4);
        body := at + 8;
        if id == "fmt " {
            format = get16(bytes, body);
            channels = get16(bytes, body + 2);
            bits = get16(bytes, body + 14);
            if format == 0xFFFE format = get16(bytes, body + 24);   // WAVE_FORMAT_EXTENSIBLE's sub-format
        } else if id == "data" {
            if format != 3 || bits != 32 || channels < 1 { print("% is format % with % bits; 32-bit float (3) was expected\n", path, format, bits); return .[], false; }
            frames := size / (4 * channels);
            result := NewArray(channels, [] float);
            for * result it.* = NewArray(frames, float);
            for i: 0..frames - 1 for c: 0..channels - 1 {
                u := get32(bytes, body + (i * channels + c) * 4);
                result[c][i] = (cast(*float) *u).*;
            }
            return result, true;
        }
        at = body + size + (size & 1);
    }
    print("% has no data chunk\n", path);
    return .[], false;
}
