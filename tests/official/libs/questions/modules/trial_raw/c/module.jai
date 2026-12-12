VERSION :: 2;
Handle :: struct { value: s32; }
read :: (handle: *Handle) -> s32 { return handle.value; }
