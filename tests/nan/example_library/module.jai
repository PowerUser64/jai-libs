// For check.jai: a library's code. It should name each line that says FOUND, and no other. Never run.
#import "Basic";
#import "Math";

Options :: struct { penalty := 1.0; other := 0.0; kind: enum { A; B; }; point: Vector2; }

beside_or     :: (o: Options) -> bool { if o.penalty != 1 || o.kind != .A return true; return false; }       // FOUND
beside_and    :: (o: Options) -> bool { if o.kind == .A && o.penalty != 1 return true; return false; }       // FOUND
as_a_value    :: (x: float64) -> bool { return x != 1; }                                                     // FOUND
itself        :: (x: float64) -> bool { is_nan := x != x; return is_nan; }                                   // FOUND
under_not     :: (x: float64) -> bool { if !(x != 1) return false; return true; }                            // FOUND
in_a_while    :: (x: float64) { n := 0; while n < 3 && x != 1 n += 1; }                                      // FOUND
as_argument   :: (x: float32) { assert(x != 0); }                                                            // FOUND
#if OS == .WINDOWS { on_windows :: (x: float64) -> bool { return x != 1; } }                                 // FOUND
#if OS == .MACOS   { on_macos   :: (x: float64) -> bool { return x != 1; } }                                 // FOUND
used_below    :: (x: $T) -> bool { return x != 1; }                                                          // FOUND
uses_it       :: () -> bool { return used_below(cast(float32) 2); }

alone         :: (x: float64) -> bool { if x != 1 return true; return ifx x != 2 then true else false; }
not_of_equal  :: (o: Options) -> bool { if !(o.penalty == 1) || !(o.other == 0) return true; return false; }
whole_numbers :: (n: int, o: Options) -> bool { return n != 1 && o.kind != .A; }
written_out   :: () -> bool { return 1.5 != 2.5; }
vectors       :: (a: Vector2, b: Vector2) -> bool { return a.x == b.x && !(a == b); }
with_a_reason :: (x: float64) -> bool {
    if !(x == x) return false;
    return x > 0 && x != 1; // no NaN: looked for above
}
