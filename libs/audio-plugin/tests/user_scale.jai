// The editor's scale when nobody says the right one: the user's own choice (gui/user_scale.jai), a guess from the monitor, and a host that
// resizes the window. No window is opened here. tests/gui_scale.jai and tests/lv2.jai have the formats, in real windows.
//
// The choice is a file in the user's configuration. Every test here points that at a folder of its own first.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "audio-plugin";
#import "audio-plugin/gui";

One_Knob :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.one-knob", name = "One Knob", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    process :: (p: *One_Knob, b: *Process_Block) {}
}

// A layout of its own, wide and low, with a control that the library knows nothing of but mouse_in, and a button for the scale.
Own_Layout :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.own-layout", name = "Own Layout", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    process :: (p: *Own_Layout, b: *Process_Block) {}
    EDITOR_SIZE :: int.[410, 150];
    EDITOR_SCALE_MENU :: false;
    editor :: (p: *Own_Layout, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        if mouse_in(ui, 300, 100, 50, 20) && ui.pressed choose_user_scale(ui, 2);
    }
}

// The user's configuration is `dir` from here on, for this process, and nothing in the environment says a scale.
use_configuration :: (dir: string) {
    #if OS == .WINDOWS { set("APPDATA", dir); set("JAI_PLUGIN_SCALE", ""); }
    else { set("XDG_CONFIG_HOME", dir); for string.["JAI_PLUGIN_SCALE", "GDK_SCALE", "GDK_DPI_SCALE", "QT_SCALE_FACTOR"] set(it, ""); }
}

set :: (name: string, value: string) {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #c_call #foreign kernel32;
        SetEnvironmentVariableA(temp_c_string(name), ifx value then temp_c_string(value) else null);
    } else {
        Posix :: #import "POSIX";
        if value Posix.setenv(temp_c_string(name), temp_c_string(value), 1);
        else     Posix.unsetenv(temp_c_string(name));
    }
}

asked_for_size: int;

// Ends a pass as [render] does, and says whether a scale was chosen in it.
scale_menu_takes :: (e: *Editor) -> bool {
    before := e.ui.scale_menu.has_chosen;
    if before render(e);
    return before && !e.ui.scale_menu.has_chosen;
}

open_test_editor :: (class: *Plugin_Class, host: *Fake_Host) -> *Editor, *Plugin_Instance {
    e, instance := make_test_editor(class, host);
    asked_for_size = 0;
    e.resized = (data: *void) { asked_for_size += 1; };
    render(e);
    return e, instance;
}

send :: (e: *Editor, kind: Ui_Event_Kind, x: float64, y: float64) { ev := Ui_Event.{kind = kind, x = x, y = y, time_ms = 1000}; render(e, *ev); }

#if OS != .MACOS {
    the_users_scale_wins_and_nonsense_is_no_choice :: (t: *Test) {
        dir := copy_string(temp_dir(t),, temp);
        use_configuration(dir);
        path := user_scale_path();
        expect(begins_with(path, dir) && contains(path, "jai-audio-plugins"), path);
        expect_equal(user_scale(), 0.0);
        s, source := decide_scale(1.25);
        expect(s == 1.25 && source == .HOST, tprint("% %", s, source));
        make_directory_if_it_does_not_exist(tprint("%/jai-audio-plugins", dir));
        for string.["1.5", "1.5\n", "  1.5  "] {
            write_entire_file(path, it);
            expect_equal(user_scale(), 1.5);
        }
        // Above the host's, and above what the system says.
        for float64.[0, 1, 1.25] {
            s, source = decide_scale(it);
            expect(s == 1.5 && source == .USER, tprint("the host said %: % %", it, s, source));
        }
        for string.["", "nan", "inf", "0", "-2", "0.4", "4.1", "1.5x", "big"] {
            write_entire_file(path, it);
            expect(user_scale() == 0, tprint("\"%\" gives %", it, user_scale()));
        }
        // The variable, for a try.
        write_entire_file(path, "1.5");
        set("JAI_PLUGIN_SCALE", "2");
        expect_equal(user_scale(), 2.0);
        set("JAI_PLUGIN_SCALE", "much");
        expect_equal(user_scale(), 1.5);
    } @test

    the_menu_chooses_a_scale_and_takes_it_back :: (t: *Test) {
        dir := copy_string(temp_dir(t),, temp);
        use_configuration(dir);
        class := make_plugin_class(One_Knob);
        host: Fake_Host;
        e, instance := open_test_editor(*class, *host);
        defer { destroy_editor(e); destroy_instance(instance); }
        set_host_scale(e, 1);
        expect(e.width == 120 && e.height == 152, tprint("% x %", e.width, e.height));
        row :: (n: int) -> float64 { return (n + 0.5) * 152 / 9; }      // nine rows, as high as the editor

        // The line that says who decided fits, for each of them.
        for Scale_Source.[.DEFAULT, .HOST, .XFT_DPI, .XSETTINGS, .GDK_ENV, .QT_ENV, .MONITOR, .WINDOWS_DPI] {
            text := tprint("Auto 300%1: %2", "%", scale_source_name(it));
            expect(below(label_width(*e.ui, text), 112), tprint("\"%\" is % wide", text, label_width(*e.ui, text)));
        }

        // On the knob, its name and its value it's the knob's: a right click does nothing there.
        for float64.[46, 75, 110] {
            send(e, .MENU, 60, it);
            expect(!e.ui.scale_menu.open, tprint("the menu opened at 60, %", it));
        }
        // On the background it opens. While it's open, nothing under it gets the press.
        send(e, .MENU, 4, 4);
        expect(e.ui.scale_menu.open, "no menu on the background");
        send(e, .MENU, 4, 4);
        expect(!e.ui.scale_menu.open, "a second right click doesn't close it");
        send(e, .MENU, 4, 4);
        send(e, .PRESS, 60, row(4));        // 150%, over the knob
        send(e, .RELEASE, 60, row(4));
        expect_equal(host.log.count, 0);
        expect(!e.ui.scale_menu.open && e.scale == 1.5 && e.scale_source == .USER, tprint("% %", e.scale, e.scale_source));
        expect(e.canvas.width == 180 && e.canvas.height == 228, tprint("% x %", e.canvas.width, e.canvas.height));
        expect_equal(asked_for_size, 1);
        expect_equal(trim(read_entire_file(user_scale_path(),, temp)), "1.5");

        // Another plugin's editor opens at it, and the host's scale doesn't change that.
        other_host: Fake_Host;
        other, other_instance := open_test_editor(*class, *other_host);
        defer { destroy_editor(other); destroy_instance(other_instance); }
        set_host_scale(other, 2);
        expect_equal(other.scale, 1.5);
        expect_equal(asked_for_size, 0);        // it opened at that size

        // Automatic: the host's again, and the file is gone.
        send(e, .MENU, 4, 4);
        send(e, .PRESS, 60, row(0));
        send(e, .RELEASE, 60, row(0));
        expect(e.scale == 1 && e.scale_source == .HOST, tprint("% %", e.scale, e.scale_source));
        expect_equal(asked_for_size, 1);
        expect(!file_exists(user_scale_path()), "the file is still there");
        // A press beside the rows closes it and chooses nothing. The knob still works.
        send(e, .PRESS, 60, 75);
        send(e, .MOVE, 60, 65);
        send(e, .RELEASE, 60, 65);
        expect(host.log.count > 0, "the knob is dead after the menu");
    } @test

    a_plugin_can_do_without_the_menu_and_choose_itself :: (t: *Test) {
        dir := copy_string(temp_dir(t),, temp);
        use_configuration(dir);
        class := make_plugin_class(Own_Layout);
        host: Fake_Host;
        e, instance := open_test_editor(*class, *host);
        defer { destroy_editor(e); destroy_instance(instance); }
        set_host_scale(e, 1);
        send(e, .MENU, 10, 10);
        expect(!e.ui.scale_menu.open, "EDITOR_SCALE_MENU :: false, and there's a menu");
        send(e, .PRESS, 310, 110);
        expect(e.scale == 2 && e.ui.scale == 2 && user_scale() == 2, tprint("% % %", e.scale, e.ui.scale, user_scale()));
        expect_equal(asked_for_size, 1);
        // With the menu back on, the control that asks mouse_in keeps the right button for itself.
        class.no_scale_menu = false;
        send(e, .MENU, 310, 110);
        expect(!e.ui.scale_menu.open, "the menu opened on a control of the plugin's own");
        send(e, .MENU, 10, 10);
        expect(e.ui.scale_menu.open, "no menu");
    } @test

    // Where the file can't be written, and while the environment says a scale, a choice still holds for the editor that it was made in.
    a_choice_that_cant_be_kept_holds_for_its_editor :: (t: *Test) {
        dir := copy_string(temp_dir(t),, temp);
        class := make_plugin_class(One_Knob);
        row :: (n: int) -> float64 { return (n + 0.5) * 152 / 9; }
        choose :: (e: *Editor, n: int) { send(e, .MENU, 4, 4); send(e, .PRESS, 60, row(n)); send(e, .RELEASE, 60, row(n)); }

        blocked := tprint("%/file", dir);
        write_entire_file(blocked, "a file where the folder should be");
        use_configuration(blocked);
        {
            host: Fake_Host;
            e, instance := open_test_editor(*class, *host);
            defer { destroy_editor(e); destroy_instance(instance); }
            set_host_scale(e, 1);
            choose(e, 4);
            expect(e.scale == 1.5 && e.scale_source == .USER && asked_for_size == 1, tprint("% %, asked %", e.scale, e.scale_source, asked_for_size));
            set_host_scale(e, 2);
            expect(e.scale == 1.5, tprint("the host's scale took its place: %", e.scale));
            choose(e, 0);
            expect(e.scale == 2 && e.scale_source == .HOST, tprint("Automatic: % %", e.scale, e.scale_source));
        }
        use_configuration(dir);
        set("JAI_PLUGIN_SCALE", "2");
        defer set("JAI_PLUGIN_SCALE", "");
        {
            host: Fake_Host;
            e, instance := open_test_editor(*class, *host);
            defer { destroy_editor(e); destroy_instance(instance); }
            set_host_scale(e, 1);
            expect_equal(e.scale, 2.0);
            choose(e, 3);
            expect(e.scale == 1.25, tprint("with JAI_PLUGIN_SCALE=2 a choice of 125 gives %", e.scale));
            choose(e, 0);
            expect(e.scale == 1 && e.scale_source == .HOST, tprint("Automatic: % %", e.scale, e.scale_source));
        }
        // A plugin's own control can say any number.
        host: Fake_Host;
        e, instance := open_test_editor(*class, *host);
        defer { destroy_editor(e); destroy_instance(instance); }
        for float64.[9, 4, 0.1, 0.5] {
            choose_user_scale(*e.ui, it);
            // The pass that's going on takes it at its end.
            expect(scale_menu_takes(e) && e.scale == ifx it_index < 2 then 4.0 else 0.5, tprint("% gives %", it, e.scale));
            // And what's kept is a choice for other editors.
            set("JAI_PLUGIN_SCALE", "");
            expect(user_scale() == e.scale, tprint("% is kept as %", it, user_scale()));       // no NaN: user_scale gives none
        }
        zero := 0.0;
        choose_user_scale(*e.ui, zero / zero);
        expect(!scale_menu_takes(e) && e.scale == 0.5, tprint("a NaN gives %", e.scale));
    } @test

    // An editor can always have the size that it has, at every DPI: hosts give it back.
    an_editor_takes_its_own_size :: (t: *Test) {
        use_configuration(copy_string(temp_dir(t),, temp));
        one := make_plugin_class(One_Knob);
        own := make_plugin_class(Own_Layout);
        differ := 0;
        for class: (*Plugin_Class).[*one, *own] {
            host: Fake_Host;
            e, instance := open_test_editor(class, *host);
            defer { destroy_editor(e); destroy_instance(instance); }
            for dpi: 97..288 {
                set_host_scale(e, dpi / 96.0);
                w, h := physical_size(e);
                fw, fh := fit_window_size(class, w, h);
                if fw != w || fh != h differ += 1;
                scale := e.scale;
                if !expect(take_window_size(e, w, h) && !e.window_sized && e.scale == scale && e.scale_source == .HOST, tprint("at % DPI % x % became %, %", dpi, w, h, e.scale, e.scale_source)) break;       // no NaN: the loop's own scales
            }
        }
        expect(differ > 0, "no size here needs it");
    } @test

    a_window_of_another_size_scales_the_editor :: (t: *Test) {
        use_configuration(copy_string(temp_dir(t),, temp));
        one := make_plugin_class(One_Knob);     // 120 x 152, higher than wide
        own := make_plugin_class(Own_Layout);   // 410 x 150
        for class: (*Plugin_Class).[*one, *own] {
            bw, bh := editor_logical_size(class);
            for w: 0..60 for h: 0..60 {
                // Every answer fits (or is the smallest), has the shape to within a pixel, and is the answer to itself.
                iw, ih := w * 33, h * 17;
                fw, fh, scale := fit_window_size(class, iw, ih);
                expect(!below(scale, 0.5) && !above(scale, 4) && scale == scale, tprint("% x %: scale %", iw, ih, scale));
                smallest := below(scale, 0.51);
                expect(smallest || (fw <= iw && fh <= ih), tprint("% x % gives % x %", iw, ih, fw, fh));
                dw := fw - bw * scale;
                dh := fh - bh * scale;
                expect(below(abs(dw), 0.5001) && below(abs(dh), 0.5001), tprint("% x % gives % x %, at %", iw, ih, fw, fh, scale));
                gw, gh := fit_window_size(class, fw, fh);
                expect(gw == fw && gh == fh, tprint("% x % gives % x % for itself", fw, fh, gw, gh));
            }
            // At each scale that a host gives, the size that's reported is one that the host can give back.
            for float64.[1, 1.25, 1.5, 1.75, 2, 3] {
                w, h := cast(int) floor(bw * it + 0.5), cast(int) floor(bh * it + 0.5);
                fw, fh := fit_window_size(class, w, h);
                expect(fw == w && fh == h, tprint("at %, % x % becomes % x %", it, w, h, fw, fh));
            }
        }
        host: Fake_Host;
        e, instance := open_test_editor(*own, *host);
        defer { destroy_editor(e); destroy_instance(instance); }
        set_host_scale(e, 1);
        expect(take_window_size(e, 820, 300), "820 x 300 isn't exact");
        expect(e.scale == 2 && e.canvas.width == 820 && e.scale_source == .WINDOW, tprint("% % %", e.scale, e.canvas.width, e.scale_source));
        expect(e.width == 410 && e.height == 150, "the layout's own size changed");
        expect_equal(asked_for_size, 0);        // the host knows: it was its idea
        expect(!use_system_scale(e) && e.scale == 2, "the system's scale took the window's place");
        expect(!take_window_size(e, 900, 300), "a size with another shape was exact");
        expect(e.canvas.width == 821 && e.canvas.height == 300, tprint("% x %", e.canvas.width, e.canvas.height));      // the most that fits: 300.4 is 300
        // A host that says the scale it said before, around a resize, leaves the window as it was dragged.
        set_host_scale(e, 1);
        expect(e.canvas.width == 821 && e.scale_source == .WINDOW, tprint("the same scale again: % %", e.canvas.width, e.scale_source));
        // The host says another, as for a window that moved to another screen: that counts again.
        set_host_scale(e, 1.5);
        expect(e.scale == 1.5 && e.scale_source == .HOST, tprint("% %", e.scale, e.scale_source));
    } @test
}

a_scale_guessed_from_the_monitor :: (t: *Test) {
    Case :: struct { m: X11_Monitor; want: float64; }
    for Case.[
        .{.{1920, 1080, 527, 296}, 1},      // 24 inches, 92 dots per inch
        .{.{2560, 1440, 597, 336}, 1},      // 27 inches, 109
        .{.{3840, 2160, 697, 392}, 1},      // 32 inches, 140
        .{.{3840, 2160, 597, 336}, 2},      // 27 inches, 163
        .{.{2880, 1800, 302, 189}, 3},      // 14 inches, 242: 2.5 is rounded up
        .{.{1440, 2560, 336, 597}, 1},      // on its side
        .{.{2560, 1440, 1600, 900}, 1},     // far away, 41
        .{.{0, 0, 0, 0}, 1}, .{.{3840, 2160, 0, 0}, 1},
        .{.{3840, 2160, 160, 90}, 1},       // a shape and no size
        .{.{3840, 2160, 597, 100}, 1},      // nonsense
    ] expect(scale_from_monitor(it.m) == it.want, tprint("% gives %", it.m, scale_from_monitor(it.m)));

    big := X11_Monitor.{3840, 2160, 597, 336};
    s, source := detect_x11_scale(.{monitor = big});
    expect(s == 2 && source == .MONITOR, tprint("% %", s, source));
    // GDK_SCALE=1 is what many Wayland desktops export, and says no more than nothing does.
    s, source = detect_x11_scale(.{monitor = big, gdk_scale = "1"});
    expect(s == 2 && source == .MONITOR, tprint("GDK_SCALE=1: % %", s, source));
    s, source = detect_x11_scale(.{monitor = big, qt_scale_factor = "1"});
    expect(s == 2 && source == .MONITOR, tprint("QT_SCALE_FACTOR=1: % %", s, source));
    // Anybody who says more than that is believed, a DPI of 96 too.
    s, source = detect_x11_scale(.{monitor = big, resources = "Xft.dpi: 96"});
    expect(s == 1 && source == .XFT_DPI, tprint("Xft.dpi 96: % %", s, source));
    s, source = detect_x11_scale(.{monitor = big, resources = "Xft.dpi: 144", gdk_scale = "1"});
    expect(s == 1.5 && source == .GDK_ENV, tprint("Xft.dpi 144: % %", s, source));
    s, source = detect_x11_scale(.{monitor = big, gdk_dpi_scale = "1.25"});
    expect(s == 1.25 && source == .GDK_ENV, tprint("GDK_DPI_SCALE: % %", s, source));
    s, source = detect_x11_scale(.{monitor = big, qt_scale_factor = "1.5"});
    expect(s == 1.5 && source == .QT_ENV, tprint("QT_SCALE_FACTOR: % %", s, source));
} @test
