// Question: can a polymorphic procedure ask with `#exists(T.name)` for a struct's own constants and procedures, count such a procedure's
// arguments, and wrap it in a procedure without a name that takes a *void? That's how audio-plugin finds an author's hooks.
#import "Basic";
With :: struct {
    NAME :: "with";
    value: s64 = 5;
    process :: (w: *With, n: s64) -> s64 { return w.value * n; }
    event :: (w: *With) { w.value += 1; }
}
Without :: struct {
    NAME :: "without";
    process :: (w: *Without, n: s64) -> s64 { return n; }
}
Erased :: struct { name: string; process: (user: *void, n: s64) -> s64; event: (user: *void); }
erase :: ($T: Type) -> Erased {
    #assert #exists(T.process) "it needs a process";
    e: Erased;
    e.name = T.NAME;
    e.process = (user: *void, n: s64) -> s64 { return T.process(cast(*T) user, n); };
    #if #exists(T.event) {
        #if #run type_info(type_of(T.event)).argument_types.count == 1
            e.event = (user: *void) { T.event(cast(*T) user); };
    }
    return e;
}
main :: () {
    w: With;
    a := erase(With);
    b := erase(Without);
    if a.event a.event(*w);
    if a.name == "with" && a.process(*w, 7) == 42 && b.event == null && b.process(null, 3) == 3 print("PASS plugin_struct_members\n");
    else print("FAIL plugin_struct_members: %, %\n", a.process(*w, 7), b.event == null);
}
