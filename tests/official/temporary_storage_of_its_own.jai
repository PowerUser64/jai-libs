// Question: can a #c_call procedure give a fresh context temporary storage on the stack, as sqlite's does for SQL functions called with no Jai around?
#import "Basic";

ID :: "temporary_storage_of_its_own";

from_c :: () -> s64 #c_call {
    result: s64;
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        text := tprint("% and %", 12, "more");
        if text.data >= page.data && text.data < page.data + page.count result = text.count;
        reset_temporary_storage();
    }
    return result;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    count := from_c();
    if count == 11 print("PASS %\n", ID); else print("FAIL %: %\n", ID, count);
}
