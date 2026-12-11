// An allocator that counts, for the tests of who allocates and who frees. All files in this folder see it.
#import "Basic";

Counts :: struct {
    allocs: int;
    frees: int;
    live: int;
}

counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    c := cast(*Counts) data;
    if mode == .ALLOCATE {
        c.allocs += 1;
        c.live += 1;
    } else if mode == .FREE && old_memory {
        c.frees += 1;
        c.live -= 1;
    } else if mode == .RESIZE {
        if !old_memory {
            c.allocs += 1;
            c.live += 1;
        }
    }
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}
