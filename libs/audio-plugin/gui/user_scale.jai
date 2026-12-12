// The scale that a user chooses for all these plugins' editors, for when neither the host nor the system says the right one. On Linux and
// Windows. It wins over both.
//
// A right click on an editor's background opens a small menu: Automatic, or a size. The choice is one number in one file, which every
// plugin built with this library reads when its editor opens:
// - Linux: `jai-audio-plugins/scale` in $XDG_CONFIG_HOME, or in ~/.config;
// - Windows: `jai-audio-plugins\scale` in %APPDATA%.
// Automatic deletes the file. `JAI_PLUGIN_SCALE=1.5` in the environment wins over the file, for a try.
//
// The menu's first line says what Automatic means there, and who said so, such as "Auto 100%: host". A user can read from it what a DAW does.
//
// A plugin can do without the menu, with `EDITOR_SCALE_MENU :: false;` in its struct, and offer the choice in its own way: [user_scale] is
// the choice, [choose_user_scale] makes one, and `ui.scale` is the scale that the editor is drawn at.

#scope_file
#import "File";
#import "File_Utilities";
#scope_export

// The user's choice, or 0 for Automatic. What isn't a number from 0.5 to 4 is no choice.
user_scale :: () -> float64 {
    #if OS == .MACOS return 0;
    tried, ok := parse_scale(environment_text("JAI_PLUGIN_SCALE"));
    if ok && tried >= MIN_EDITOR_SCALE && tried <= MAX_EDITOR_SCALE return tried;
    path := user_scale_path();
    if !path return 0;
    text, read := read_entire_file(path, log_errors = false,, temp);
    if !read return 0;
    chosen, number := parse_scale(text);
    if number && chosen >= MIN_EDITOR_SCALE && chosen <= MAX_EDITOR_SCALE return chosen;
    return 0;
}

// Chooses a scale for all plugins, or 0 for Automatic, and gives it to this editor after the pass that's going on. Others take it when they
// open. From an `editor` procedure, for a plugin with a control of its own for it. Scales go from 0.5 to 4: others become the nearest, and
// a NaN chooses nothing.
//
// If the choice can't be kept, or JAI_PLUGIN_SCALE is set, it still holds for this editor while it's open.
choose_user_scale :: (ui: *Ui, scale: float64) {
    if !(scale == scale) return;
    ui.scale_menu.chosen = ifx scale <= 0 then 0.0 else clamp(scale, MIN_EDITOR_SCALE, MAX_EDITOR_SCALE);
    ui.scale_menu.has_chosen = true;
    ui.redraw_again = true;
}

// Who said a scale, in a word that fits the smallest editor's menu.
scale_source_name :: (source: Scale_Source) -> string {
    if source == {
        case .HOST;        return "host";
        case .XFT_DPI;     return "Xft.dpi";
        case .XSETTINGS;   return "settings";
        case .GDK_ENV;     return "GTK";
        case .QT_ENV;      return "Qt";
        case .MONITOR;     return "monitor";
        case .WINDOWS_DPI; return "Windows";
        case .DEFAULT;     return "unknown";
        case .USER;        return "chosen";
        case .WINDOW;      return "window";
    }
    return "system";
}

// The file with the choice, in temporary storage, or "" if the environment doesn't say where.
user_scale_path :: () -> string {
    #if OS == .WINDOWS {
        folder := environment_text("APPDATA");
        if !folder return "";
        return tprint("%\\jai-audio-plugins\\scale", folder);
    } else {
        // An empty or relative one doesn't count, as the XDG base directory specification says.
        folder := environment_text("XDG_CONFIG_HOME");
        if folder && folder[0] == #char "/" return tprint("%/jai-audio-plugins/scale", folder);
        home := environment_text("HOME");
        if !home || home[0] != #char "/" return "";
        return tprint("%/.config/jai-audio-plugins/scale", home);
    }
}

// The menu's state, across passes.
Scale_Menu :: struct {
    open: bool;
    asked: bool;            // this pass's event is a right click
    x: float64;
    y: float64;
    has_chosen: bool;       // [choose_user_scale] was called in this pass
    chosen: float64;

    // Input to the menu while it's open. The widgets under it get none of it.
    mouse_x: float64 = -1;
    mouse_y: float64 = -1;
    pressed: bool;
}

#scope_module

SCALE_CHOICES :: float64.[0, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3];      // 0: Automatic

withhold_input_for_scale_menu :: (ui: *Ui) {
    menu := *ui.scale_menu;
    if !menu.open return;
    menu.mouse_x, menu.mouse_y = ui.mouse_x, ui.mouse_y;
    menu.pressed = ui.pressed;
    ui.mouse_x, ui.mouse_y = -1, -1;
    ui.pressed = false;
    ui.double_clicked = false;
    ui.wheel = 0;
}

// Opens the menu for a right click on the background, handles its input, and draws it over everything else, last in a pass. True if a scale
// was chosen: the editor has been drawn again by then.
scale_menu_pass :: (e: *Editor) -> chose: bool {
    ui := *e.ui;
    menu := *ui.scale_menu;
    if menu.asked {
        menu.asked = false;
        // A second right click closes it.
        menu.open = !menu.open && !ui.on_control && ui.active < 0 && !ui.preset_list.open && !e.class.no_scale_menu;
        menu.x, menu.y = ui.mouse_x, ui.mouse_y;
        menu.mouse_x, menu.mouse_y = -1, -1;
        menu.pressed = false;
    }
    if menu.open {
        rows, columns, row_h, column_w := scale_menu_layout(ui);
        w, h := columns * column_w, rows * row_h;
        x := clamp(menu.x, 0, max(ui.width - w, 0));
        y := clamp(menu.y, 0, max(ui.height - h, 0));
        hover := -1;
        if menu.mouse_x >= x && menu.mouse_x < x + w && menu.mouse_y >= y && menu.mouse_y < y + h {
            hover = cast(int) floor((menu.mouse_x - x) / column_w) * rows + cast(int) floor((menu.mouse_y - y) / row_h);
            if hover >= SCALE_CHOICES.count hover = -1;
        }
        if menu.pressed {
            menu.pressed = false;
            menu.open = false;
            if hover >= 0 choose_user_scale(ui, SCALE_CHOICES[hover]);
            ui.redraw_again = true;
            e.dirty = true;
        } else {
            now := ifx e.has_choice then e.choice else user_scale();
            fill_rect_l(ui, x, y, w, h, ui.theme.header);
            for SCALE_CHOICES {
                rx := x + (it_index / rows) * column_w;
                ry := y + (it_index % rows) * row_h;
                if it_index == hover fill_rect_l(ui, rx, ry, column_w, row_h, ui.theme.track);
                text := ifx it == 0 then automatic_text(e) else tprint("%1%2", cast(int) floor(it * 100 + 0.5), "%");
                label(ui, rx + 6, ry + (row_h - 8) / 2, fit_label(ui, text, column_w - 8), ifx it == now then ui.theme.accent else ui.theme.text);
            }
        }
    }
    if !menu.has_chosen return false;
    menu.has_chosen = false;
    if !keep_user_scale(menu.chosen) print("audio-plugin: can't keep the chosen scale in \"%\", so it holds for this editor only\n", user_scale_path(), to_standard_error = true);
    e.has_choice = true;
    e.choice = menu.chosen;
    e.window_sized = false;
    if use_system_scale(e, native_parent(e)) && e.resized e.resized(ui.host.data);
    else render(e);
    return true;
}

// The menu's shape in logical pixels: one column if the editor is high enough for it.
scale_menu_layout :: (ui: *Ui) -> rows: int, columns: int, row_h: float64, column_w: float64 {
    rows := clamp(cast(int) floor(ui.height / 12.0), 1, SCALE_CHOICES.count);
    columns := (SCALE_CHOICES.count + rows - 1) / rows;
    return rows, columns, min(18.0, cast(float64) ui.height / rows), min(120.0, cast(float64) ui.width / columns);
}

// "Auto 150%: host".
automatic_text :: (e: *Editor) -> string {
    scale, source := decide_automatic_scale(e);
    return tprint("Auto %1%2: %3", cast(int) floor(scale * 100 + 0.5), "%", scale_source_name(source));
}

decide_automatic_scale :: (e: *Editor) -> scale: float64, source: Scale_Source {
    if e.host_scale > 0 return e.host_scale, .HOST;
    s, source := detect_system_scale(native_parent(e), e);
    return s, source;
}

// Writes the choice, or for 0 deletes it. Whether it worked.
keep_user_scale :: (scale: float64) -> bool {
    path := user_scale_path();
    if !path return false;
    if scale == 0 return !file_exists(path) || file_delete(path);
    folder := path;
    while folder.count && folder[folder.count - 1] != #char "/" && folder[folder.count - 1] != #char "\\" folder.count -= 1;
    folder.count -= 1;
    if !make_directory_if_it_does_not_exist(folder, recursive = true) return false;
    return write_entire_file(path, tprint("%\n", formatFloat(scale, trailing_width = 2, zero_removal = .YES)));
}

#scope_file

native_parent :: (e: *Editor) -> *void {
    #if OS == .WINDOWS return e.window.parent;
    else return null;
}

// A variable of the environment, in temporary storage, or "".
environment_text :: (name: string) -> string {
    #if OS == .WINDOWS {
        Utf8 :: #import "Windows_Utf8";
        buffer: [1024] u16;
        n := GetEnvironmentVariableW(wide(name), buffer.data, buffer.count);
        if n == 0 || n >= buffer.count return "";
        return Utf8.wide_to_utf8(buffer.data, cast(s32) n,, temp);
    } else {
        Posix :: #import "POSIX";
        v := Posix.getenv(temp_c_string(name));
        return ifx v then to_string(v) else "";
    }
}

#if OS == .WINDOWS GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #c_call #foreign kernel32;
