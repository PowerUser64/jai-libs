// A binding of a few lines. raw.jai is the bindings' own, with this one's name in it: assemble.sh checks that.
#load "raw.jai";
Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
raw_version :: () -> int { return C.VERSION; }
