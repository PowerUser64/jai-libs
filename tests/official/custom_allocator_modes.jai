// Question: does an allocator procedure of our own work as uniform's scratch memory does: called for ALLOCATE, RESIZE and FREE with these five
// parameters, with a Pool behind it for what doesn't fit?
#import "Basic";
#import "Pool";

ID :: "custom_allocator_modes";

Scratch :: struct { used: int; buffer: [] u8; pool: Pool; }

scratch_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    scratch := cast(*Scratch) data;
    if mode == .ALLOCATE || mode == .RESIZE {
        start := (scratch.used + 15) & ~15;
        result: *void;
        if start + size <= scratch.buffer.count {
            result = scratch.buffer.data + start;
            scratch.used = start + size;
        } else {
            result = get(*scratch.pool, size);
        }
        if mode == .RESIZE && old_memory memcpy(result, old_memory, min(old_size, size));
        return result;
    }
    if mode == .FREE return null;
    return pool_allocator_proc(mode, size, old_size, old_memory, *scratch.pool);
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    buffer: [256] u8 = ---;
    scratch: Scratch;
    scratch.buffer = buffer;
    set_allocators(*scratch.pool);
    total := 0;
    {
        push_allocator(scratch_proc, *scratch);
        numbers: [..] int;
        for 1..1000 array_add(*numbers, it);
        for numbers total += it;
    }
    release(*scratch.pool);
    if total == 500500 print("PASS %\n", ID);
    else print("FAIL %: the sum is %\n", ID, total);
}
