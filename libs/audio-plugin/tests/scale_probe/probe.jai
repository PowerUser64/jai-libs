// Opens the gain example's editor through CLAP and VST3, as the test host, and checks that each comes up at
// the scale the system gives, without the test setting anything: for CI, after the real xrdb has set Xft.dpi on an
// Xvfb started with -noreset (else the server would clear it when xrdb disconnects). Build the plugins first, then
// from libs/audio-plugin:
//   jaic tests/scale_probe/probe.jai -import_dir .. -import_dir ../../bindings -exe .build/scale_probe && .build/scale_probe 1.5
#import "Basic";
#import "Math";
#import "audio-plugin/host";
#import "vst3";

main :: () {
    // A host keeps its X connection while a plugin asks for the scale. Without one here, closing the CLAP editor below
    // leaves the server with no clients: Xvfb without -noreset resets and refuses connections meanwhile, the VST3 view's
    // detection can't connect, and it reports scale 1 whatever the system says. Seen on CI as 120 x 152.
    #if OS == .LINUX resources_display();
    args := get_command_line_arguments();
    want: float64 = 1;
    if args.count > 1 want = string_to_float64(args[1]);
    root := tprint("%../..", #filepath);
    ww := cast(int) floor(120 * want + 0.5);
    wh := cast(int) floor(152 * want + 0.5);
    failed := false;
    check :: (format: string, w: int, h: int, caller := #scope_caller) #expand {
        ok := w == ww && h == wh;
        print("scale_probe: % editor % x %, want % x % (scale %): %\n", format, w, h, ww, wh, want, ifx ok then "ok" else "WRONG");
        if !ok caller.failed = true;
    }

    {
        library, error := open_clap(tprint("%/examples/gain/Gain.clap", root));
        if error { print("scale_probe: %\n", error); exit(1); }
        plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.gain", 48000, 512);
        if plugin_error { print("scale_probe: %\n", plugin_error); exit(1); }
        error = open_editor(plugin);
        if error { print("scale_probe: %\n", error); exit(1); }
        w, h: u32;
        gui_extension(plugin).get_size(plugin.plugin, *w, *h);
        check("CLAP", w, h);
        close_editor(plugin);
        close(*plugin);
        close(*library);
    }
    {
        library, error := open_vst3(tprint("%/examples/gain/Gain.vst3", root));
        if error || !library.classes.count { print("scale_probe: %\n", error); exit(1); }
        plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
        if plugin_error { print("scale_probe: %\n", plugin_error); exit(1); }
        view := plugin.controller.lpVtbl.createView(plugin.controller, "editor".data);
        size: Vst3.ViewRect;
        view.lpVtbl.getSize(view, *size);
        check("VST3", size.right - size.left, size.bottom - size.top);
        view.lpVtbl.release(view);
        close(*plugin);
        close(*library);
    }
    if failed exit(1);
}
