// Parameter smoothing: a value that glides to a new target instead of jumping, so gain or cutoff changes don't click.

// How a [Smoother] moves towards its target.
Smoother_Mode :: enum u8 {
    EXPONENTIAL; // A one-pole lowpass: after the smoothing time it has covered 1 - 1/e (63.2%) of the way
    LINEAR; // A straight ramp that lands exactly on the target after the smoothing time, rounded to whole samples
}

// A smoothed parameter. Set a target with [set_target] at any sample; each [tick] moves one sample towards it, so
// changes are sample-accurate. Never allocates. The zero value doesn't smooth: it jumps to each target.
//
// ```jai
// #import "Math";
// s: Smoother;
// init(*s, time_ms = 10, rate = 1000, mode = .LINEAR);
// set_target(*s, 1);
// for 1..9 tick(*s);
// assert(abs(tick(*s) - 1) < 1.0e-6 && !is_smoothing(s));
// ```
Smoother :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Smoother: T must be float32 or float64";
    mode: Smoother_Mode;
    current: T;
    target: T;
    coefficient: T = 1; // EXPONENTIAL: the fraction of the remaining distance covered each sample
    step: T; // LINEAR: the change each sample
    steps: int; // LINEAR: samples a ramp takes
    remaining: int; // LINEAR: samples left in this ramp
}

// Sets the smoothing time and mode, and puts the value at `value` with nothing to do. For `.EXPONENTIAL`, `time_ms` is
// the time constant; for `.LINEAR`, the length of every ramp. A time of 0 makes it jump.
init :: (s: *Smoother($T), time_ms: float64, rate: float64, mode := Smoother_Mode.EXPONENTIAL, value: float64 = 0.0) {
    s.* = .{};
    s.mode = mode;
    samples := time_ms * 0.001 * rate;
    if mode == .EXPONENTIAL {
        s.coefficient = cast(T) (ifx samples > 0 then 1 - exp(-1 / samples) else 1.0);
    } else {
        s.steps = cast(int) (samples + 0.5);
    }
    reset(s, cast(T) value);
}

// Moves the target, from the next [tick]. Giving it the target it already has changes nothing, so a plugin can call
// this every block with its parameter's value, and a `.LINEAR` ramp still lands after its time. Doesn't allocate.
set_target :: (s: *Smoother($T), target: T) {
    if target == s.target return;
    s.target = target;
    if s.mode == .LINEAR {
        if s.steps <= 0 || target == s.current {
            s.remaining = 0;
            s.current = target;
        } else {
            s.remaining = s.steps;
            s.step = (target - s.current) / cast(T) s.steps;
        }
    }
}

// Jumps to `value`, as both the current value and the target.
reset :: (s: *Smoother($T), value: T) {
    s.current = value;
    s.target = value;
    s.remaining = 0;
}

// Moves one sample towards the target and returns the new value.
tick :: inline (s: *Smoother($T)) -> T {
    if s.mode == .LINEAR {
        if s.remaining > 0 {
            s.remaining -= 1;
            if s.remaining == 0 s.current = s.target;
            else s.current += s.step;
        }
    } else {
        next := s.current + s.coefficient * (s.target - s.current);
        if next == s.current next = s.target; // Too close for the type to move: land
        s.current = next;
    }
    return s.current;
}

// Whether the value is still moving towards the target.
is_smoothing :: (s: Smoother($T)) -> bool {
    return !(s.current == s.target);
} @UseResult

// Fills `output` with the next `output.count` values.
process :: (s: *Smoother($T), output: [] T) {
    for *output it.* = tick(s);
}

// Multiplies `buffer` by the next `buffer.count` values: a smoothed gain.
apply :: (s: *Smoother($T), buffer: [] T) {
    if !is_smoothing(s.*) {
        g := s.current;
        for *buffer it.* *= g;
        return;
    }
    for *buffer it.* *= tick(s);
}
