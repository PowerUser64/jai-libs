VERSION :: 1;
Handle :: struct { version: s64; value: s64; }
read :: (handle: *Handle) -> s64 { return handle.value; }
