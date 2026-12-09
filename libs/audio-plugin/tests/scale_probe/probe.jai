// Opens the gain example's editor through CLAP, VST3 and VST 2, as the test host, and checks that each comes up at
// the scale the system gives, without the test setting anything: for CI, after the real xrdb has set Xft.dpi on an
// Xvfb started with -noreset (else the server would clear it when xrdb disconnects). Build the plugins first, then
// from libs/audio-plugin:
//   jaic tests/scale_probe/probe.jai -import_dir .. -import_dir ../../bindings -exe .build/scale_probe && .build/scale_probe 1.5
#import "Basic";
#import "Math";
#import "audio-plugin/host";
#import "vst2";
#import "vst3";

main :: () {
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
    {
        library, error := open_vst2(tprint("%/examples/gain/Gain.so", root));
        if error { print("scale_probe: %\n", error); exit(1); }
        plugin, plugin_error := create_vst2_plugin(*library);
        if plugin_error { print("scale_probe: %\n", plugin_error); exit(1); }
        rect: *Vst2_Rect;
        dispatch(plugin.instance, .EDITOR_GET_RECT, ptr = *rect);
        check("VST 2", rect.right - rect.left, rect.bottom - rect.top);
        dispatch(plugin.instance, .EDITOR_CLOSE);
        close(*plugin);
        close(*library);
    }
    if failed exit(1);
}
