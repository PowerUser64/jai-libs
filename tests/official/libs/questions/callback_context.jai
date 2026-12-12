// Question: can C call back into a nested #c_call procedure that restores the caller's context from a pointer? That is how
// sherpa-onnx's generate hands audio to a Jai callback. C's qsort stands in for the library.
#import "Basic";
libc :: #system_library "libc";
qsort :: (base: *void, count: u64, size: u64, compare: (a: *void, b: *void) -> s32 #c_call) #foreign libc;

Thunk :: struct { calls: int; caller: *#Context; }
thunk: Thunk;

main :: () {
    thunk.caller = *context;
    compare :: (a: *void, b: *void) -> s32 #c_call {
        result: s32;
        push_context thunk.caller.* {
            thunk.calls += 1;
            text := tprint("%", (cast(*s32) a).*);  // needs a context
            if text.count result = (cast(*s32) a).* - (cast(*s32) b).*;
        }
        return result;
    }
    numbers := s32.[3, 1, 2];
    qsort(numbers.data, 3, 4, compare);
    if numbers[0] == 1 && numbers[1] == 2 && numbers[2] == 3 && thunk.calls > 0 print("PASS callback_context\n");
    else print("FAIL callback_context: %, % calls\n", numbers, thunk.calls);
}
