// Run by tests/clap.jai: loads Probe.clap, turns on its `allocate` parameter if the second argument is "yes", and
// processes one block. The audio thread's allocator should stop it before it prints "process returned".
#import "Basic";
#import "audio-plugin/host";

main :: () {
    args := get_command_line_arguments();
    if args.count < 3 { print("usage: allocates <Probe.clap> yes|no\n"); exit(2); }
    library, error := open_clap(args[1]);
    defer close(*library);
    if error { print("%\n", error); exit(2); }
    plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.probe");
    defer close(*plugin);
    if plugin_error { print("%\n", plugin_error); exit(2); }
    allocate := find_param(plugin, "Allocate");
    if allocate < 0 { print("no Allocate parameter\n"); exit(2); }
    if args[2] == "yes" set_param(plugin, plugin.params[allocate].id, 1);
    l, r: [64] float;
    process(plugin, .[l, r], .[l, r]);
    print("process returned\n");
}
