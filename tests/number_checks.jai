// Loaded by the integration test and the demo: comparisons of floats as values, which a NaN fails. `x < 1` as a value is true with a NaN on the official compiler, and right as the whole condition of an `if`:
// entry 49 of docs/OFFICIAL_JAI_COMPATIBILITY.md. tests/nan finds where a check does without them.
is_below    :: (x: float64, limit: float64) -> bool { if x < limit  return true; return false; }
is_at_most  :: (x: float64, limit: float64) -> bool { if x <= limit return true; return false; }
is_above    :: (x: float64, limit: float64) -> bool { if x > limit  return true; return false; }
is_at_least :: (x: float64, limit: float64) -> bool { if x >= limit return true; return false; }
