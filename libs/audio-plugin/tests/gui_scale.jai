// The editor's scale (gui/scale.jai): detection from made-up X11 resources, XSETTINGS bytes, environment values and
// Windows DPIs, so it runs anywhere with no HiDPI screen; the host's scale winning; the custom editor's golden images
// at 1.25x, 1.5x and 2x; and, from the gain's test in tests/clap.jai, [scale_editor_checks] through real windows.
//
// Expected values are worked out by hand: a scale is the DPI over 96 (144 / 96 = 1.5, 120 / 96 = 1.25), times
// GDK_SCALE and GDK_DPI_SCALE, or QT_SCALE_FACTOR; a size is round(logical * scale): Gain's 120 x 152 is 180 x 228
// at 1.5, 150 x 190 at 1.25, 240 x 304 at 2 and 300 x 380 at 2.5.

// XSETTINGS bytes as a manager writes them (the XSETTINGS specification's layout), with one string setting before
// Xft/DPI so the parser has to step over it. `dpi` in 1024ths of a dot per inch.
xsettings_bytes :: (dpi: s32, big_endian := false, with_dpi := true) -> [] u8 {
    out: [..] u8;
    out.allocator = temp;
    put8 :: (v: u8) #expand { array_add(*out, v); }
    put16 :: (v: u32) #expand { if big_endian { put8(xx (v >> 8)); put8(xx (v & 0xFF)); } else { put8(xx (v & 0xFF)); put8(xx (v >> 8)); } }
    put32 :: (v: u32) #expand {
        if big_endian { put8(xx (v >> 24)); put8(xx ((v >> 16) & 0xFF)); put8(xx ((v >> 8) & 0xFF)); put8(xx (v & 0xFF)); }
        else { put8(xx (v & 0xFF)); put8(xx ((v >> 8) & 0xFF)); put8(xx ((v >> 16) & 0xFF)); put8(xx (v >> 24)); }
    }
    put_name :: (name: string) #expand { for 0..name.count - 1 put8(name[it]); while out.count % 4 put8(0); }
    put8(ifx big_endian then cast(u8) 1 else 0); put8(0); put8(0); put8(0);
    put32(7);                                       // serial
    put32(ifx with_dpi then cast(u32) 2 else 1);    // settings
    // Net/ThemeName = "Adwaita": a string, its name 14 bytes padded to 16, its value 7 padded to 8.
    put8(1); put8(0); put16(14); put_name("Net/ThemeName"); put32(0);
    put32(7); put_name("Adwaita");
    if with_dpi {
        put8(0); put8(0); put16(7); put_name("Xft/DPI"); put32(0);
        put32(cast,no_check(u32) dpi);
    }
    return out;
}

x11_scale_from_resources :: (t: *Test) {
    s, source := detect_x11_scale(.{resources = "Xft.antialias:\t1\nXft.dpi:\t144\nXft.hinting:\t1\n"});
    expect_equal(s, 1.5);
    expect_equal(source, Scale_Source.XFT_DPI);
    s, source = detect_x11_scale(.{resources = "Xft.dpi: 120"});
    expect_equal(s, 1.25);
    // The tight name wins over loose ones wherever they are; a comment doesn't count.
    expect_equal(xft_dpi_from_resources("*dpi:\t192\nXft.dpi:\t120\nXft*dpi:\t96\n"), 120.0);
    expect_equal(xft_dpi_from_resources("*dpi:\t192\nXft*dpi:\t144\n"), 144.0);
    expect_equal(xft_dpi_from_resources("!Xft.dpi:\t144\n"), 0.0);
    expect_equal(xft_dpi_from_resources("Xft.dpi:\tlots\n"), 0.0);
    expect_equal(xft_dpi_from_resources("Xft.dpi:\t96.5\n"), 96.5);
    // Nothing at all is 1.
    s, source = detect_x11_scale(.{});
    expect_equal(s, 1.0);
    expect_equal(source, Scale_Source.DEFAULT);
} @test

x11_scale_from_xsettings :: (t: *Test) {
    expect_equal(xft_dpi_from_xsettings(xsettings_bytes(144 * 1024)), 144.0);
    expect_equal(xft_dpi_from_xsettings(xsettings_bytes(120 * 1024, big_endian = true)), 120.0);
    expect_equal(xft_dpi_from_xsettings(xsettings_bytes(-1)), 0.0);           // -1: the default
    expect_equal(xft_dpi_from_xsettings(xsettings_bytes(0, with_dpi = false)), 0.0);
    // Cut short anywhere, it's nothing, not a crash.
    bytes := xsettings_bytes(144 * 1024);
    for 0..bytes.count - 1 expect_equal(xft_dpi_from_xsettings(array_view(bytes, 0, it)), 0.0);
    // Used only when the resources have no Xft.dpi.
    s, source := detect_x11_scale(.{xsettings = xsettings_bytes(144 * 1024)});
    expect_equal(s, 1.5);
    expect_equal(source, Scale_Source.XSETTINGS);
    s, source = detect_x11_scale(.{resources = "Xft.dpi: 192", xsettings = xsettings_bytes(144 * 1024)});
    expect_equal(s, 2.0);
    expect_equal(source, Scale_Source.XFT_DPI);
} @test

x11_scale_from_the_environment :: (t: *Test) {
    s, source := detect_x11_scale(.{gdk_scale = "2"});
    expect_equal(s, 2.0);
    expect_equal(source, Scale_Source.GDK_ENV);
    // GTK's documented pairing for a doubled font DPI: GDK_SCALE=2, GDK_DPI_SCALE=0.5, Xft.dpi 192: 2 in all.
    s = detect_x11_scale(.{resources = "Xft.dpi: 192", gdk_scale = "2", gdk_dpi_scale = "0.5"});
    expect_equal(s, 2.0);
    s = detect_x11_scale(.{gdk_dpi_scale = "1.25"});
    expect_equal(s, 1.25);
    s = detect_x11_scale(.{xsettings = xsettings_bytes(120 * 1024), gdk_scale = "2"});
    expect_equal(s, 2.5);
    // GDK_SCALE must be a whole number; a bad one is ignored, and the next source counts.
    s, source = detect_x11_scale(.{gdk_scale = "1.5", qt_scale_factor = "1.5"});
    expect_equal(s, 1.5);
    expect_equal(source, Scale_Source.QT_ENV);
    s = detect_x11_scale(.{resources = "Xft.dpi: 120", qt_scale_factor = "2"});
    expect_equal(s, 2.5);
    // GTK's wins over Qt's; they aren't multiplied.
    s, source = detect_x11_scale(.{gdk_scale = "2", qt_scale_factor = "2"});
    expect_equal(s, 2.0);
    expect_equal(source, Scale_Source.GDK_ENV);
    s, source = detect_x11_scale(.{gdk_scale = "", qt_scale_factor = "-1", resources = "Xft.dpi: 144"});
    expect_equal(s, 1.5);
    expect_equal(source, Scale_Source.XFT_DPI);
} @test

windows_dpi_as_a_scale :: (t: *Test) {
    expect_equal(scale_from_dpi(96), 1.0);
    expect_equal(scale_from_dpi(120), 1.25);
    expect_equal(scale_from_dpi(144), 1.5);
    expect_equal(scale_from_dpi(192), 2.0);
    expect_equal(scale_from_dpi(0), 1.0);
} @test

// The host's scale stays, whatever the system says after.
host_scale_wins :: (t: *Test) {
    use_configuration(copy_string(temp_dir(t),, temp));
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    // The size in pixels changed, but set_host_scale says whether the host must be asked for a new size, and on macOS
    // it needn't be: sizes it sees are points, which a scale doesn't change. The checks below see that the scale took.
    expect_equal(set_host_scale(e, 1.5), OS != .MACOS);
    expect_equal(e.scale_source, Scale_Source.HOST);
    expect(!use_system_scale(e), "the system's scale replaced the host's");
    expect_equal(e.scale, 1.5);
    w, h := physical_size(e);
    expect(w == 630 && h == 390 && e.canvas.width == 630, tprint("% x %", w, h));
    expect(!set_host_scale(e, 1.5), "the same scale again changed the size");
} @test

custom_editor_renders_at_each_scale :: (t: *Test) {
    class := make_plugin_class(Custom_Tester);
    for scale: float.[1.25, 1.5, 2] {
        host: Fake_Host;
        e, instance := make_test_editor(*class, *host, scale);
        defer { destroy_editor(e); destroy_instance(instance); }
        w := cast(int) floor(260 * scale + 0.5);
        h := cast(int) floor(110 * scale + 0.5);
        expect(e.canvas.width == w && e.canvas.height == h, tprint("at % the canvas is % x %", scale, e.canvas.width, e.canvas.height));
        render(e);
        expect_golden(e.canvas, ifx scale == 1.25 then "custom_editor_1_25x" else ifx scale == 1.5 then "custom_editor_1_5x" else "custom_editor_2x");      // no NaN: the loop's own scales
    }
} @test

// Through the test host and real windows: each format's editor comes up at the scale the system gives, follows it
// while open, and the host's own scale wins. On Linux, with Xft.dpi and XSETTINGS set on the X server (Xvfb in CI)
// by the test itself; elsewhere, the host's scale only, and the system's is printed.
scale_editor_checks :: () {
    vst3_path := tprint("%../examples/gain/Gain.vst3", #filepath);

    #if OS == .LINUX {
        if !getenv_set("DISPLAY") {
            expect(!getenv_set("CI"), "no X server in CI: the tests should run under xvfb-run");
            print("scale_editor_checks: skipped, no X server\n");
            return;
        }
        Posix :: #import "POSIX";
        // The environment would change the answers: these checks set it themselves.
        for name: string.["GDK_SCALE", "GDK_DPI_SCALE", "QT_SCALE_FACTOR"] Posix.unsetenv(temp_c_string(name));
        saved := get_x_resources();
        defer set_x_resources(saved);

        // CLAP: Xft.dpi 144 at creation, 192 while open, then the host's 1.25 wins over a later 96.
        set_x_resources("Xft.dpi:\t144\n");
        {
            library: Clap_Library;
            plugin := open_gain(*library);
            defer { close(*plugin); close(*library); }
            g := gui_extension(plugin);
            error := open_editor(plugin);
            expect_equal(error, "");
            if error return;
            w, h: u32;
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 180 && h == 228, tprint("CLAP at Xft.dpi 144: % x %, want 180 x 228", w, h));
            cw, ch := x_window_size(plugin.editor.display, plugin.editor.child);
            expect(cw == 180 && ch == 228, tprint("CLAP's window at Xft.dpi 144: % x %", cw, ch));
            print("scale_editor_checks: CLAP at Xft.dpi 144 came up at % x % (scale %)\n", w, h, w / 120.0);
            // Input is in pixels: 75 pixels up at 1.5 is 50 logical, the same 21 dB as at 1x.
            run_timers(plugin, 2);
            send_mouse(plugin, .PRESS, 90, 126, 1000);
            send_mouse(plugin, .MOVE, 90, 96, 1050);
            send_mouse(plugin, .MOVE, 93, 51, 1100);
            send_mouse(plugin, .RELEASE, 93, 51, 1150);
            run_timers(plugin, 2);
            value := param_value(plugin, GAIN_PARAM);
            expect(below(abs(value - 21), 1.0e-9), tprint("after a 75-pixel drag at 1.5 Gain is %, want 21", value));

            set_x_resources("Xft.dpi:\t192\n");
            run_timers(plugin, 3);
            expect(plugin.resize_requests == 1 && plugin.resize_width == 240 && plugin.resize_height == 304, tprint("CLAP asked for % x % (% requests), want 240 x 304", plugin.resize_width, plugin.resize_height, plugin.resize_requests));
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 240 && h == 304, tprint("CLAP after Xft.dpi 192: % x %", w, h));
            cw, ch = x_window_size(plugin.editor.display, plugin.editor.child);
            expect(cw == 240 && ch == 304, tprint("CLAP's window after Xft.dpi 192: % x %", cw, ch));

            expect(g.set_scale(plugin.plugin, 1.25), "set_scale was refused");
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 150 && h == 190, tprint("CLAP after set_scale(1.25): % x %", w, h));
            cw, ch = x_window_size(plugin.editor.display, plugin.editor.child);
            expect(cw == 150 && ch == 190, tprint("CLAP's window after set_scale(1.25): % x %", cw, ch));
            set_x_resources("Xft.dpi:\t96\n");
            run_timers(plugin, 3);
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 150 && h == 190 && plugin.resize_requests == 1, tprint("the system's scale replaced the host's: % x %", w, h));

            // The user drags the window's edge: the host asks what would fit, gives that, and the contents scale.
            hints: C.clap_gui_resize_hints;
            expect(g.can_resize(plugin.plugin) && g.get_resize_hints(plugin.plugin, *hints));
            expect(hints.preserve_aspect_ratio && hints.aspect_ratio_width == 120 && hints.aspect_ratio_height == 152, tprint("%", hints));
            w, h = 300, 310;
            expect(g.adjust_size(plugin.plugin, *w, *h) && h <= 310 && w == 245, tprint("300 x 310 was adjusted to % x %", w, h));
            expect(!g.set_size(plugin.plugin, 300, 310), "a size with another shape was taken");
            expect(g.set_size(plugin.plugin, w, h), "the adjusted size was refused");
            // At 109 DPI the editor's own size isn't the one that its height gives, and the host may give it back.
            expect(g.set_scale(plugin.plugin, 109.0 / 96));
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 136 && h == 173, tprint("at 109 DPI: % x %", w, h));
            expect(g.adjust_size(plugin.plugin, *w, *h) && w == 136 && h == 173, tprint("its own size was adjusted to % x %", w, h));
            expect(g.set_size(plugin.plugin, 136, 173), "its own size was refused");
            w, h = 245, 310;
            expect(g.set_size(plugin.plugin, w, h), "245 x 310 was refused");
            gw, gh: u32;
            g.get_size(plugin.plugin, *gw, *gh);
            cw, ch = x_window_size(plugin.editor.display, plugin.editor.child);
            expect(gw == w && gh == h && cw == w && ch == h, tprint("after set_size % x %: % x %, the window % x %", w, h, gw, gh, cw, ch));
            close_editor(plugin);
        }

        // XSETTINGS when the resources have no Xft.dpi: 120, then 192 while open; then GDK_SCALE=2 on top of 120.
        set_x_resources("");
        manager, ok := start_xsettings_manager(xsettings_bytes(120 * 1024));
        defer stop_xsettings_manager(*manager);
        expect(ok, "couldn't become the XSETTINGS manager");
        {
            library: Clap_Library;
            plugin := open_gain(*library);
            defer { close(*plugin); close(*library); }
            g := gui_extension(plugin);
            expect_equal(open_editor(plugin), "");
            w, h: u32;
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 150 && h == 190, tprint("CLAP at XSETTINGS Xft/DPI 120: % x %, want 150 x 190", w, h));
            set_xsettings(*manager, xsettings_bytes(192 * 1024));
            run_timers(plugin, 3);
            expect(plugin.resize_width == 240 && plugin.resize_height == 304, tprint("CLAP asked for % x % after XSETTINGS 192", plugin.resize_width, plugin.resize_height));
            close_editor(plugin);

            set_xsettings(*manager, xsettings_bytes(120 * 1024));
            Posix.setenv("GDK_SCALE", "2", 1);
            expect_equal(open_editor(plugin), "");
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 300 && h == 380, tprint("CLAP at Xft/DPI 120 and GDK_SCALE=2: % x %, want 300 x 380", w, h));
            Posix.unsetenv("GDK_SCALE");
            close_editor(plugin);
        }
        stop_xsettings_manager(*manager);

        // VST3: getSize before attached, the window, a change while open through IPlugFrame::resizeView, and
        // setContentScaleFactor winning.
        set_x_resources("Xft.dpi:\t144\n");
        {
            library, error := open_vst3(vst3_path);
            defer close(*library);
            expect_equal(error, "");
            if error || !library.classes.count return;
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if plugin_error return;
            c := plugin.controller;
            view := c.lpVtbl.createView(c, "editor".data);
            expect(view != null);
            if !view return;
            defer view.lpVtbl.release(view);
            frame := make_test_frame();
            view.lpVtbl.setFrame(view, *frame.frame);
            size: Vst3.ViewRect;
            view.lpVtbl.getSize(view, *size);
            expect(size.right - size.left == 180 && size.bottom - size.top == 228, tprint("VST3 at Xft.dpi 144: %", size));
            window, window_error := open_host_window(cast(u32) (size.right - size.left), cast(u32) (size.bottom - size.top));
            defer close_host_window(*window);
            expect_equal(window_error, "");
            if window_error return;
            expect_equal(view.lpVtbl.attached(view, cast(*void) window.parent, "X11EmbedWindowID".data), Vst3.kResultOk);
            child := find_editor_child(*window);
            cw, ch := x_window_size(window.display, child);
            expect(cw == 180 && ch == 228, tprint("VST3's window at Xft.dpi 144: % x %", cw, ch));
            print("scale_editor_checks: VST3 at Xft.dpi 144 came up at % x %\n", cw, ch);
            // No IRunLoop from this frame, so the test polls as the host's timer would: through the view's timer.
            set_x_resources("Xft.dpi:\t192\n");
            poll_vst3_view(view);
            expect(frame.calls == 1 && frame.width == 240 && frame.height == 304, tprint("VST3 resizeView: % calls, % x %", frame.calls, frame.width, frame.height));
            scale: *Vst3.IPlugViewContentScaleSupport;
            view.lpVtbl.queryInterface(view, *Vst3.IPlugViewContentScaleSupport_iid, cast(**void) *scale);
            expect(scale != null);
            if scale {
                scale.lpVtbl.setContentScaleFactor(scale, 1.25);
                expect(frame.width == 150 && frame.height == 190, tprint("VST3 after setContentScaleFactor(1.25): % x %", frame.width, frame.height));
                cw, ch = x_window_size(window.display, window.child);
                expect(cw == 150 && ch == 190, tprint("VST3's window after setContentScaleFactor(1.25): % x %", cw, ch));
                set_x_resources("Xft.dpi:\t96\n");
                calls := frame.calls;
                poll_vst3_view(view);
                expect(frame.calls == calls, "the system's scale replaced the host's (VST3)");
                // The user drags the window's edge.
                expect_equal(view.lpVtbl.canResize(view), Vst3.kResultTrue);
                rect := Vst3.ViewRect.{0, 0, 300, 310};
                expect_equal(view.lpVtbl.checkSizeConstraint(view, *rect), Vst3.kResultTrue);
                expect(rect.right == 245 && rect.bottom == 310, tprint("300 x 310 was constrained to %", rect));
                expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultOk);
                view.lpVtbl.getSize(view, *size);
                cw, ch = x_window_size(window.display, window.child);
                expect(size.right - size.left == 245 && size.bottom - size.top == 310 && cw == 245 && ch == 310, tprint("after onSize: %, the window % x %", size, cw, ch));
                expect_equal(frame.calls, calls);       // the host knows its own size
                // Its own size at 109 DPI, given back.
                scale.lpVtbl.setContentScaleFactor(scale, 109.0 / 96);
                view.lpVtbl.getSize(view, *rect);
                expect(rect.right == 136 && rect.bottom == 173, tprint("at 109 DPI: %", rect));
                expect_equal(view.lpVtbl.checkSizeConstraint(view, *rect), Vst3.kResultTrue);
                expect(rect.right == 136 && rect.bottom == 173, tprint("its own size was constrained to %", rect));
                expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultOk);
                view.lpVtbl.getSize(view, *rect);
                expect(rect.right == 136 && rect.bottom == 173, tprint("its own size became %", rect));
                scale.lpVtbl.release(scale);
            }
            view.lpVtbl.removed(view);
        }

        // VST3 again: setContentScaleFactor before the editor exists sizes it from the start, and the system can't
        // change it. Xft.dpi is 96 from above, so a window at 1.25 can only be the host's.
        {
            library, error := open_vst3(vst3_path);
            defer close(*library);
            expect_equal(error, "");
            if error || !library.classes.count return;
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if plugin_error return;
            c := plugin.controller;
            view := c.lpVtbl.createView(c, "editor".data);
            expect(view != null);
            if !view return;
            defer view.lpVtbl.release(view);
            scale: *Vst3.IPlugViewContentScaleSupport;
            view.lpVtbl.queryInterface(view, *Vst3.IPlugViewContentScaleSupport_iid, cast(**void) *scale);
            expect(scale != null);
            if !scale return;
            defer scale.lpVtbl.release(scale);
            scale.lpVtbl.setContentScaleFactor(scale, 1.25);
            size: Vst3.ViewRect;
            view.lpVtbl.getSize(view, *size);
            expect(size.right - size.left == 150 && size.bottom - size.top == 190, tprint("VST3 size after setContentScaleFactor(1.25) before opening: %", size));
            window, window_error := open_host_window(150, 190);
            defer close_host_window(*window);
            expect_equal(window_error, "");
            if window_error return;
            expect_equal(view.lpVtbl.attached(view, cast(*void) window.parent, "X11EmbedWindowID".data), Vst3.kResultOk);
            cw, ch := x_window_size(window.display, find_editor_child(*window));
            expect(cw == 150 && ch == 190, tprint("VST3's window, scaled before opening: % x %", cw, ch));
            view.lpVtbl.getSize(view, *size);
            expect(size.right - size.left == 150 && size.bottom - size.top == 190, tprint("VST3 size once open: %", size));
            view.lpVtbl.removed(view);
        }

        // The menu, through a real window: a right click on the background, then 150%, and the host is asked for the new size. Then Automatic.
        set_x_resources("Xft.dpi:\t96\n");
        {
            library: Clap_Library;
            plugin := open_gain(*library);
            defer { close(*plugin); close(*library); }
            g := gui_extension(plugin);
            expect_equal(open_editor(plugin), "");
            right_click :: (plugin: Clap_Instance, x: int, y: int) {
                ev := Scale_Host.make_x_event(Scale_Host.X_BUTTON_PRESS, plugin.editor.child, x, y, button = 3, time = 500);
                Scale_Host.x11.SendEvent(plugin.editor.display, plugin.editor.child, 0, Scale_Host.X_BUTTON_PRESS_MASK, *ev);
                Scale_Host.x11.Sync(plugin.editor.display, 0);
                run_timers(plugin, 2);
            }
            choose :: (plugin: Clap_Instance, row: int, scale: float64) {
                x := cast(int) (60 * scale);
                y := cast(int) ((row + 0.5) * 152 / 9 * scale);
                send_mouse(plugin, .PRESS, x, y, 1000);
                send_mouse(plugin, .RELEASE, x, y, 1010);
                run_timers(plugin, 2);
            }
            right_click(plugin, 60, 70);            // the knob: nothing
            right_click(plugin, 4, 4);
            choose(plugin, 4, 1);
            w, h: u32;
            g.get_size(plugin.plugin, *w, *h);
            cw, ch := x_window_size(plugin.editor.display, plugin.editor.child);
            expect(w == 180 && h == 228 && cw == 180 && ch == 228, tprint("after 150%1 in the menu: %2 x %3, the window %4 x %5", "%", w, h, cw, ch));
            expect(plugin.resize_requests == 1 && plugin.resize_width == 180 && plugin.resize_height == 228, tprint("the host was asked % times, for % x %", plugin.resize_requests, plugin.resize_width, plugin.resize_height));
            expect(g.set_scale(plugin.plugin, 2));
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 180 && h == 228, tprint("the host's 2 won over the user's 1.5: % x %", w, h));
            right_click(plugin, 4, 4);
            choose(plugin, 0, 1.5);
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 240 && h == 304, tprint("after Automatic, with the host's 2: % x %", w, h));
            expect_equal(param_value(plugin, GAIN_PARAM), 0.0);     // the menu's presses didn't reach the knob
            close_editor(plugin);
        }

        // LV2: Xft.dpi with a silent host, and the host's ui:scaleFactor, which wins.
        set_x_resources("Xft.dpi:\t144\n");
        for float64.[0, 1.25, 2] {
            asked_w, asked_h, cw, ch, error := lv2_editor_size(tprint("%../examples/gain/Gain.lv2", #filepath), it);
            expect_equal(error, "");
            scale := ifx it == 0 then 1.5 else it;      // no NaN: the loop's own scales
            w, h := cast(int) floor(120 * scale + 0.5), cast(int) floor(152 * scale + 0.5);
            expect(asked_w == w && asked_h == h && cw == w && ch == h, tprint("LV2, the host said %: it asked for % x %, and the window is % x %, want % x %", it, asked_w, asked_h, cw, ch, w, h));
        }

        // VST3 with no X server to answer, as while Xvfb resets after its last client left: the environment's scale
        // still counts (QT_SCALE_FACTOR 1.25 on 96 DPI), and the answer isn't kept, so once the server answers, its
        // Xft.dpi 144 counts. unix:2999 is a display with no server: the first expect shows it.
        {
            library, error := open_vst3(vst3_path);
            defer close(*library);
            expect_equal(error, "");
            if error || !library.classes.count return;
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if plugin_error return;
            display := copy_temporary_string(to_string(Posix.getenv("DISPLAY")));
            set_x_resources("Xft.dpi:\t144\n");
            Posix.setenv("DISPLAY", "unix:2999", 1);
            Posix.setenv("QT_SCALE_FACTOR", "1.25", 1);
            scale, source, read := detect_system_scale();
            expect(!read && scale == 1.25 && source == .QT_ENV, tprint("with no X server: scale % from %, read %; want 1.25 from QT_ENV, not read", scale, source, read));
            c := plugin.controller;
            view := c.lpVtbl.createView(c, "editor".data);
            expect(view != null);
            size: Vst3.ViewRect;
            if view view.lpVtbl.getSize(view, *size);
            Posix.setenv("DISPLAY", temp_c_string(display), 1);
            Posix.unsetenv("QT_SCALE_FACTOR");
            if !view return;
            defer view.lpVtbl.release(view);
            expect(size.right - size.left == 150 && size.bottom - size.top == 190, tprint("VST3 with no X server and QT_SCALE_FACTOR 1.25: %, want 150 x 190", size));
            view.lpVtbl.getSize(view, *size);
            expect(size.right - size.left == 180 && size.bottom - size.top == 228, tprint("VST3 once the X server answers with Xft.dpi 144: %, want 180 x 228", size));
        }
    } else {
        // The host's scale (none on macOS, where sizes are points), and the system's printed.
        library: Clap_Library;
        plugin := open_gain(*library);
        defer { close(*plugin); close(*library); }
        g := gui_extension(plugin);
        expect_equal(open_editor(plugin), "");
        w, h: u32;
        g.get_size(plugin.plugin, *w, *h);
        #if OS == .MACOS {
            drawn, backing := editor_view_scales(plugin);
            print("scale_editor_checks: macOS backingScaleFactor %, the editor draws at %, CLAP size % x % points\n", backing, drawn, w, h);
            expect(drawn == backing, tprint("the editor draws at %, the window's backing scale is %", drawn, backing));
            expect(w == 120 && h == 152, tprint("CLAP on macOS: % x % points", w, h));
            expect(!g.set_scale(plugin.plugin, 2), "macOS took set_scale");
        } else {
            print("scale_editor_checks: Windows CLAP editor came up at % x % (scale %)\n", w, h, w / 120.0);
            expect(g.set_scale(plugin.plugin, 1.5));
            g.get_size(plugin.plugin, *w, *h);
            expect(w == 180 && h == 228, tprint("CLAP after set_scale(1.5): % x %", w, h));
        }
        close_editor(plugin);

        // VST3's host scale before the editor exists. macOS has no such thing: sizes are points there.
        #if OS == .WINDOWS {
            library2, error := open_vst3(vst3_path);
            defer close(*library2);
            expect_equal(error, "");
            if !error && library2.classes.count {
                plugin2, plugin_error := create_plugin(*library2, library2.classes[0].cid, 48000, 512);
                defer close(*plugin2);
                expect_equal(plugin_error, "");
                if !plugin_error {
                    c := plugin2.controller;
                    view := c.lpVtbl.createView(c, "editor".data);
                    expect(view != null);
                    if view {
                        scale: *Vst3.IPlugViewContentScaleSupport;
                        view.lpVtbl.queryInterface(view, *Vst3.IPlugViewContentScaleSupport_iid, cast(**void) *scale);
                        expect(scale != null);
                        if scale {
                            scale.lpVtbl.setContentScaleFactor(scale, 1.5);
                            size: Vst3.ViewRect;
                            view.lpVtbl.getSize(view, *size);
                            expect(size.right - size.left == 180 && size.bottom - size.top == 228, tprint("VST3 size after setContentScaleFactor(1.5): %", size));
                            scale.lpVtbl.release(scale);
                        }
                        view.lpVtbl.release(view);
                    }
                }
            }
        }
    }
}

#scope_file

Scale_Host :: #import "audio-plugin/host";     // by name: the GUI module has its own X11 calls

#if OS == .LINUX {
    Lv2_Size :: struct { w: s32; h: s32; }

    // Opens the LV2 editor in a window, with ui:scaleFactor among the host's options unless `scale` is 0: the size that it asked the host for,
    // and the size of its window.
    lv2_editor_size :: (bundle: string, scale: float64) -> asked_w: int, asked_h: int, w: int, h: int, error: string {
        library, error := open_lv2(bundle);
        if error return 0, 0, 0, 0, error;
        defer close(*library);
        parent, parent_error := open_host_window(800, 600);
        if parent_error return 0, 0, 0, 0, parent_error;
        defer close_host_window(*parent);
        map := Lv2.URID_Map.{null, (handle: *void, uri: *u8) -> u32 #c_call {
            push_context,defer_pop;
            for string.[Lv2.UI__scaleFactor, Lv2.ATOM__Float] if to_string(uri) == it return cast(u32) it_index + 1;
            return 99;
        }};
        factor := cast(float32) scale;
        other: s32 = 7;
        options: [3] Lv2.Options_Option;
        options[0].key = 50; options[0].size = 4; options[0].type = 51; options[0].value = *other;      // one that the editor doesn't know
        options[1].key = 1;  options[1].size = 4; options[1].type = 2;  options[1].value = *factor;
        asked: Lv2_Size;
        resize := Lv2.UI_Resize.{*asked, (handle: *void, w: s32, h: s32) -> s32 #c_call { (cast(*Lv2_Size) handle).* = .{w, h}; return 0; }};
        f_parent  := Lv2.Feature.{Lv2.UI__parent.data, cast(*void) parent.parent};
        f_resize  := Lv2.Feature.{Lv2.UI__resize.data, *resize};
        f_map     := Lv2.Feature.{Lv2.URID__map.data, *map};
        f_options := Lv2.Feature.{Lv2.OPTIONS__options.data, options.data};
        features  := (*Lv2.Feature).[*f_parent, *f_resize, *f_map, null, null];
        if scale > 0 features[3] = *f_options;
        widget: *void;
        u := library.ui_descriptor;
        ui := u.instantiate(u, temp_c_string(library.uri), "".data, (controller: *void, port: u32, size: u32, protocol: u32, buffer: *void) #c_call {}, null, *widget, features.data);
        if !ui return 0, 0, 0, 0, "the UI didn't instantiate";
        w, h := x_window_size(parent.display, cast(u64) widget);
        u.cleanup(ui);
        return asked.w, asked.h, w, h, "";
    }
}

getenv_set :: (name: string) -> bool {
    #if OS != .WINDOWS {
        Posix :: #import "POSIX";
        return Posix.getenv(temp_c_string(name)) != null;
    }
    return false;
}

// An IPlugFrame that records resizeView, and offers nothing else (no IRunLoop).
Test_Frame :: struct {
    frame: Vst3.IPlugFrame;
    calls: int;
    width: s32;
    height: s32;
}

test_frame_vtable: Vst3.IPlugFrameVtbl;

make_test_frame :: () -> *Test_Frame {
    test_frame_vtable.queryInterface = (this: *void, iid: *Vst3.TUID, obj: **void) -> Vst3.tresult #c_call { if obj obj.* = null; return Vst3.kNoInterface; };
    test_frame_vtable.addRef = (this: *void) -> u32 #c_call { return 1; };
    test_frame_vtable.release = (this: *void) -> u32 #c_call { return 1; };
    test_frame_vtable.resizeView = (this: *void, view: *Vst3.IPlugView, size: *Vst3.ViewRect) -> Vst3.tresult #c_call {
        f := cast(*Test_Frame) this;
        f.calls += 1;
        f.width = size.right - size.left;
        f.height = size.bottom - size.top;
        return Vst3.kResultOk;
    };
    f := New(Test_Frame,, temp);
    f.frame.lpVtbl = *test_frame_vtable;
    return f;
}

// What a host's IRunLoop does: calls the view's ITimerHandler.
poll_vst3_view :: (view: *Vst3.IPlugView) {
    timer: *Vst3.Linux_ITimerHandler;
    view.lpVtbl.queryInterface(view, *Vst3.Linux_ITimerHandler_iid, cast(**void) *timer);
    if !timer return;
    for 1..3 timer.lpVtbl.onTimer(timer);
    timer.lpVtbl.release(timer);
}
