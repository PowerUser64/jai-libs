// Delay lines: a ring buffer read at a whole number of samples, or between samples by linear, cubic (third-order
// Lagrange) or first-order allpass interpolation, with a delay that may change every sample.
//
// The allpass read follows STK's DelayA (Perry Cook and Gary Scavone, MIT-like license), keeping its fraction from
// 0.5 up to 1.5 samples, where the filter's delay is nearly flat; Lagrange interpolation is the textbook formula
// (Laakso, Välimäki, Karjalainen and Laine, "Splitting the unit delay", IEEE Signal Processing Magazine, 1996).
//
// Which read to use: linear is cheapest and dulls the top octave when the fraction is near 1/2; cubic keeps more of it
// and suits a delay that moves, as in chorus, flanging or vibrato; allpass passes every frequency at full level but has
// a state, so its delay should change slowly or not at all, as in a tuned string or a comb.

// A delay line of samples of type `T`, `float32` or `float64`. [init] allocates it from `context.allocator`; [close]
// frees it. Writing and reading never allocate. A delay of 0 reads the sample written last.
//
// ```jai
// line: Delay_Line;
// init(*line, max_delay = 4);
// defer close(*line);
// for 1..5 write(*line, cast(float) it);
// assert(read(*line, 0) == 5 && read(*line, 3) == 2);
// assert(read_linear(*line, 0.5) == 4.5);
// ```
Delay_Line :: struct (T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.Delay_Line: T is float32 or float64");
    buffer: [] T;           // a power of two long, at least max_delay + 3
    mask: int;
    next: int;              // where the next sample is written
    max_delay: int;         // the longest delay a read may ask for, in samples
    allpass_output: T;      // read_allpass's last output, its one sample of state
    allocator: Allocator;
}

// Makes room for delays up to `max_delay` samples, from `context.allocator`, all zero. Calling it again frees the old
// buffer first.
init :: (line: *Delay_Line($T), max_delay: int) {
    assert(max_delay >= 0, "dsp.init: a Delay_Line's max_delay must be 0 or more, not %", max_delay);
    close(line);
    size := 4;
    while size < max_delay + 3 size *= 2;
    line.allocator = context.allocator;
    line.buffer = NewArray(size, T);
    line.mask = size - 1;
    line.max_delay = max_delay;
} @Opens

// Frees the buffer. Safe twice and on a zero value.
close :: (line: *Delay_Line) {
    if line.buffer.data {
        push_allocator(line.allocator);
        array_free(line.buffer);
    }
    line.* = .{};
}

// Sets every sample and the allpass state to zero, keeping the buffer.
reset :: (line: *Delay_Line) {
    for * line.buffer it.* = 0;
    line.allpass_output = 0;
}

// Adds one sample to the line. Doesn't allocate.
write :: inline (line: *Delay_Line($T), x: T) {
    assert(line.buffer.count > 0, "dsp.write: init the Delay_Line first");
    line.buffer[line.next] = x;
    line.next = (line.next + 1) & line.mask;
}

// The sample written `delay` writes ago, clamped to 0 up to max_delay: `read(line, 0)` is the last one written.
read :: inline (line: *Delay_Line($T), delay: int) -> T {
    assert(line.buffer.count > 0, "dsp.read: init the Delay_Line first");
    d := clamp(delay, 0, line.max_delay);
    return line.buffer[(line.next - 1 - d) & line.mask];
}

// Reads between samples, joining the two nearest with a straight line. `delay` is clamped to 0 up to max_delay.
read_linear :: (line: *Delay_Line($T), delay: float64) -> T {
    d := clamp(delay, 0.0, cast(float64) line.max_delay);
    whole := cast(int) floor(d);
    f := cast(T) (d - whole);
    a := sample_at(line, whole);
    b := sample_at(line, whole + 1);
    return a + f * (b - a);
}

// Reads between samples with a cubic through the four nearest, third-order Lagrange interpolation: exact for any cubic
// signal, and linear in phase when the fraction is 1/2. It needs a sample on each side, so `delay` is clamped to 1 up
// to max_delay (a max_delay of 0 reads delay 0).
read_cubic :: (line: *Delay_Line($T), delay: float64) -> T {
    if line.max_delay < 1 return read(line, 0);
    d := clamp(delay, 1.0, cast(float64) line.max_delay);
    whole := cast(int) floor(d);
    f := d - whole;
    // The points sit at delays whole-1, whole, whole+1 and whole+2, and the read at whole+f.
    hm1 := -f * (f - 1) * (f - 2) / 6;
    h0 := (f + 1) * (f - 1) * (f - 2) / 2;
    h1 := -(f + 1) * f * (f - 2) / 2;
    h2 := (f + 1) * f * (f - 1) / 6;
    return cast(T) (hm1 * sample_at(line, whole - 1) + h0 * sample_at(line, whole) + h1 * sample_at(line, whole + 1) + h2 * sample_at(line, whole + 2));
}

// Reads between samples through a first-order allpass filter: every frequency at full level, the delay exact at low
// frequencies and less at high ones. It keeps one sample of state in the line, so call it once per sample written,
// from one place; a jump in `delay` leaves a short transient. `delay` is clamped to 0.5 up to max_delay.
read_allpass :: (line: *Delay_Line($T), delay: float64) -> T {
    if line.max_delay < 1 return read(line, 0);
    d := clamp(delay, 0.5, cast(float64) line.max_delay);
    whole := cast(int) floor(d);
    alpha := d - whole;
    if alpha < 0.5 { alpha += 1; whole -= 1; }
    // H(z) = (eta + z^-1) / (1 + eta z^-1), whose delay at DC is alpha.
    eta := cast(T) ((1 - alpha) / (1 + alpha));
    y := eta * (sample_at(line, whole) - line.allpass_output) + sample_at(line, whole + 1);
    line.allpass_output = y;
    return y;
}

// Writes `x`, then returns the sample `delay` writes before it: `tick(line, x, 0)` is `x`. Doesn't allocate.
tick :: inline (line: *Delay_Line($T), x: T, delay: int) -> T {
    write(line, x);
    return read(line, delay);
}

#scope_file

// The sample `delay` writes ago, unclamped: the buffer has room for max_delay + 2.
sample_at :: inline (line: *Delay_Line($T), delay: int) -> T {
    return line.buffer[(line.next - 1 - delay) & line.mask];
}
