// Run by tests/vst3.jai: if the second argument is "yes", sets the probe's allocation switch (allocate_switch.jai),
// then loads Probe.vst3 and processes one block. The audio thread's allocator should stop it before it prints "process returned".
#import "Basic";
#import "audio-plugin/host";
#load "allocate_switch.jai";

main :: () {
    args := get_command_line_arguments();
    if args.count < 3 { print("usage: allocates_vst3 <Probe.vst3> yes|no\n"); exit(2); }
    if args[2] == "yes" request_probe_allocation();
    library, error := open_vst3(args[1]);
    defer close(*library);
    if error { print("%\n", error); exit(2); }
    if !library.classes.count { print("no classes\n"); exit(2); }
    plugin, plugin_error := create_plugin(*library, library.classes[0].cid);
    defer close(*plugin);
    if plugin_error { print("%\n", plugin_error); exit(2); }
    l, r: [64] float;
    process(plugin, .[l, r], .[l, r]);
    print("process returned\n");
}
