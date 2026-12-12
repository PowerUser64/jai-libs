// Question: does an allocator of our own, put in the context, see a test's allocations and frees, and does context.stack_trace name the procedure and line that
// asked? The project's test module finds leaks so.
#import "Basic";

ID :: "tracking_allocator";

live, allocated, freed: int;
place: string;
place_line: int;

ours :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    parent := context.default_allocator;
    if mode == .ALLOCATE || (mode == .RESIZE && !old_memory) {   // an array grows from nothing with a RESIZE on Jacket
        live += 1; allocated += 1;
        node := context.stack_trace;
        while node {
            if node.info && node.info.name == "leaks" { place = node.info.name; place_line = node.line_number; break; }
            node = node.next;
        }
    }
    if mode == .FREE && old_memory { live -= 1; freed += 1; }
    return parent.proc(mode, size, old_size, old_memory, parent.data);
}

leaks :: () { p := alloc(100); }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    mine := context;
    a: Allocator;
    a.proc = ours;
    mine.allocator = a;
    push_context mine {
        list: [..] int;
        for 1..1000 array_add(*list, it);
        array_free(list);
        free(copy_string("x"));
        t := tprint("% isn't seen", "temporary storage");
    }
    balanced := live == 0 && allocated >= 2;
    push_context mine { leaks(); }
    print("% %: balanced at 0 %, the leak leaves % (1 wanted), made in \"%\" at line %\n", ifx balanced && live == 1 && place == "leaks" then "PASS" else "FAIL", ID, balanced, live, place, place_line);
}
