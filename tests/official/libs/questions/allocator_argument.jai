// Question: does `f(x,, Allocator.{ procedure, *data })` run f with that allocator? sherpa-onnx's tests count allocations so.
#import "Basic";
seen: int;
counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    count := cast(*int) data;
    if mode == .ALLOCATE count.* += 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}
main :: () {
    text := copy_string("abc",, Allocator.{ counting, *seen });
    if text == "abc" && seen == 1 print("PASS allocator_argument\n");
    else print("FAIL allocator_argument: % allocations\n", seen);
}
