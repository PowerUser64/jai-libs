// Another version of modules/trial_raw, whose raw module is different.
#load "raw.jai";
Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return cast(s32) C.read(*w.handle); }
raw_version :: () -> int { return C.VERSION; }
