// Opens the VST3 bundle that it's given, as a host does, and closes it: tests/build_plugin/check.jai compiles it and starts it, so that the
// plugin's code runs in a process of its own rather than inside the compiler. Exits with 0 if it opened, and says why not otherwise.
#import "Basic";
#import "audio-plugin/host";

main :: () {
    words := get_command_line_arguments();
    if words.count != 2 { print("usage: open_vst3 <bundle>\n"); exit(2); }
    vst3, error := open_vst3(words[1]);
    if error { print("%\n", error); exit(1); }
    close(*vst3);
}
