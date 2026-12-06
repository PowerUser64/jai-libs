// An echo: a short burst of white noise through a delay line with feedback, 150 ms between echoes, each half as loud
// as the one before (-6 dB), with the delay swaying by a millisecond so the echoes waver like tape's. An envelope
// follower measures each echo's peak, printed in dB: about 6.5 dB apart, a little more than 6 as the cubic read
// dulls the top octave on each pass. It runs with denormals flushed, so it needs compiled code, not -interp.
//
// Build from libs/dsp: jaic examples/delay.jai -import_dir .. -exe .build/delay && .build/delay
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;

main :: () {
    line: Delay_Line;
    init(*line, max_delay = cast(int) (0.2 * RATE));
    defer close(*line);

    burst: White_Noise;
    init(*burst, seed = 42);
    wobble: Poly_Blep_Oscillator(float64);
    init(*wobble, RATE, 0.5, .SINE);
    follower: Envelope_Follower;
    init(*follower, RATE, attack_ms = 0.5, release_ms = 20);

    DELAY :: 0.150 * RATE;
    FEEDBACK :: 0.5;
    ECHOES :: 6;
    peaks: [ECHOES + 1] float;
    with_denormals_flushed(#code {
        for n: 0..cast(int) (DELAY * (ECHOES + 1)) - 1 {
            dry := ifx n < 480 then tick(*burst) else 0;          // 10 ms of noise
            delay := DELAY + 48 * tick(*wobble);                  // ±1 ms
            wet := read_cubic(*line, delay - 1);                  // written after reading: one sample less
            write(*line, dry + FEEDBACK * wet);
            out := dry + FEEDBACK * wet;
            echo := clamp(cast(int) ((n + 2400) / DELAY), 0, ECHOES);
            peaks[echo] = max(peaks[echo], tick(*follower, out));
        }
    });
    for peaks {
        print("% % dB\n", ifx it_index == 0 then "burst  " else tprint("echo %", it_index), formatFloat(amplitude_to_db(it), trailing_width = 1));
    }
}
