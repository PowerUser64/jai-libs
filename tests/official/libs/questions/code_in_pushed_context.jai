// Question: can a macro push a context with its own allocator and temporary storage, and insert the caller's `#code` in it, in a #c_call
// procedure whose variables that code uses? Every call from a host into audio-plugin runs that way.
#import "Basic";

pages: int;
counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    if mode == .ALLOCATE pages += 1;
    fresh: #Context;
    return fresh.allocator.proc(mode, size, old_size, old_memory, fresh.allocator.data);
}

in_own_context :: (body: Code) #expand {
    __own: #Context;
    __own.allocator = .{counting, null};
    push_context __own {
        __page: [256] u8 = ---;
        __storage: Temporary_Storage_Paged_Alloc;
        __storage.data = __page.data;
        __storage.size = __page.count;
        __storage.overflow_allocator = context.allocator;
        context.temporary_storage = cast(*Temporary_Storage) *__storage;
        defer reset_temporary_storage();
        #insert body;
    }
}

from_c :: (count: s32) -> s32 #c_call {
    length: s32;
    in_own_context(#code {
        text := "";
        for 1..count text = tprint("%-%", text, it);
        length = cast(s32) text.count;
    });
    return length;
}

main :: () {
    short := from_c(9);
    small := pages;
    long := from_c(200);
    if short == 18 && small == 0 && long == 692 && pages > 0 print("PASS code_in_pushed_context\n");
    else print("FAIL code_in_pushed_context: lengths % and % (18 and 692 wanted); allocations % and then % (0 and then some wanted)\n", short, long, small, pages);
}
