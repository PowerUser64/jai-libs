// The editor every plugin gets: a header with its name, a preset selector if it has presets, then a knob for each
// parameter (a switch for each bool), in rows of up to four. A plugin can draw its own layout instead, with the same widgets: see [Plugin_Class.editor].
// An Editor is format-neutral: an adapter gives it an Editor_Host for the edits and a parent window to open in.

CELL_W :: 100.0;
CELL_H :: 108.0;
HEADER_H :: 34.0;
PADDING :: 10.0;
MAX_COLUMNS :: 4;

// The parameters the generic editor shows: all but the hidden ones.
visible_params :: (class: *Plugin_Class) -> int {
    n := 0;
    for class.params if !(it.flags & .HIDDEN) n += 1;
    return n;
}

// The editor's size in logical pixels: the plugin's own EDITOR_SIZE, or what the generic layout needs.
editor_logical_size :: (class: *Plugin_Class) -> width: int, height: int {
    if class.editor && class.editor_width > 0 return class.editor_width, class.editor_height;
    n := max(visible_params(class), 1);
    columns := min(n, MAX_COLUMNS);
    rows := (n + MAX_COLUMNS - 1) / MAX_COLUMNS;
    width := cast(int) (columns * CELL_W + 2 * PADDING);
    height := cast(int) (HEADER_H + rows * CELL_H + PADDING + generic_group_height(class));
    if class.presets.count return max(width, PRESET_EDITOR_MIN_W), height + cast(int) PRESET_BAR_H;
    return width, height;
}

GROUP_H :: 20.0;    // a heading over each run of parameters with one group, when the rows are broken for it

// Whether the generic editor is laid out by group: some parameter has one.
has_groups :: (class: *Plugin_Class) -> bool {
    for class.params if it.group return true;
    return false;
}

// How much taller the generic editor is for its groups: a heading each, and their rows not sharing with the next's.
generic_group_height :: (class: *Plugin_Class) -> float64 {
    if !has_groups(class) return 0;
    n := max(visible_params(class), 1);
    plain_rows := (n + MAX_COLUMNS - 1) / MAX_COLUMNS;
    rows, headings := generic_group_layout(class);
    return (rows - plain_rows) * CELL_H + headings * GROUP_H;
}

// The rows and headings the generic editor has when it's laid out by group.
generic_group_layout :: (class: *Plugin_Class) -> rows: int, headings: int {
    rows, headings, in_row := 0;
    group := "";
    first := true;
    for class.params {
        if it.flags & .HIDDEN continue;
        if first || it.group != group {
            if in_row { rows += 1; in_row = 0; }
            if it.group headings += 1;
            group = it.group;
            first = false;
        }
        in_row += 1;
        if in_row == MAX_COLUMNS { rows += 1; in_row = 0; }
    }
    if in_row rows += 1;
    return rows, headings;
}

// Whether hosts may resize this plugin's editor: a layout of its own, with EDITOR_LIMITS.
editor_can_resize :: (class: *Plugin_Class) -> bool #no_context {
    return class.editor_min_width > 0;
}

// The nearest size to `w` by `h`, in logical pixels, that the editor can have.
fit_editor_size :: (class: *Plugin_Class, w: int, h: int) -> width: int, height: int {
    if !editor_can_resize(class) { width, height := editor_logical_size(class); return width, height; }
    return clamp(w, class.editor_min_width, class.editor_max_width), clamp(h, class.editor_min_height, class.editor_max_height);
}

// The size an editor of this instance opens at: the size the host last gave it, or the plugin's own.
instance_editor_size :: (instance: *Plugin_Instance) -> width: int, height: int {
    if instance.editor_width > 0 return instance.editor_width, instance.editor_height;
    width, height := editor_logical_size(instance.class);
    return width, height;
}

// Resizes the editor, as a host asks, to the nearest size it can have, in logical pixels. The canvas and the window
// follow, and the next pass draws at the new size: `ui.width` and `ui.height` say what it is. The instance remembers it, for its state and
// for the next editor, unless `remember` is false.
set_editor_size :: (e: *Editor, w: int, h: int, remember := true) {
    fw, fh := fit_editor_size(e.class, w, h);
    if fw == e.width && fh == e.height return;
    e.width, e.height = fw, fh;
    if remember {
        e.instance.editor_width, e.instance.editor_height = fw, fh;
        e.known_width, e.known_height = fw, fh;
    }
    make_editor_canvas(e);
    render(e);
    resize_window(e);
}

// For a format whose host sets the size of the editor's own view (AU), in logical pixels: the editor takes the nearest size it can have,
// which is the size the view gets. `following` says that it comes from [view_size_after], which then goes on from what was asked for,
// before the limits. Until the editor is `settled`, the size is this editor's alone, and no state holds it: one that the host gave while it was
// setting its window up isn't the user's. A size that isn't a number changes nothing.
take_view_size :: (e: *Editor, w: float64, h: float64, following := false) -> width: float64, height: float64 {
    if is_number(w) && is_number(h) {
        asked_w := clamp(w, 0, 100000);
        asked_h := clamp(h, 0, 100000);
        set_editor_size(e, cast(int) floor(asked_w + 0.5), cast(int) floor(asked_h + 0.5), remember = e.settled);
        e.asked_width  = ifx following then asked_w else cast(float64) e.width;
        e.asked_height = ifx following then asked_h else cast(float64) e.height;
    }
    return cast(float64) e.width, cast(float64) e.height;
}

// The size to give an editor's view when the view it's in goes from one size to another: the difference more than it asked for last. With
// the size it took instead, a window that went past the editor's limits and back would leave it too small. Where the view didn't fit into the
// other one before, or has no room at all now, or isn't `settled`, the host is still arranging them, and it keeps its size.
view_size_after :: (e: *Editor, old_w: float64, old_h: float64, new_w: float64, new_h: float64) -> width: float64, height: float64 {
    side :: (asked: float64, size: int, old: float64, new: float64, settled: bool) -> float64 {
        from := ifx asked >= 0 then asked else cast(float64) size;
        if !settled || from > old + 1 || new < 1 return from;       // 1: sizes are rounded
        return from + new - old;
    }
    return side(e.asked_width, e.width, old_w, new_w, e.settled), side(e.asked_height, e.height, old_h, new_h, e.settled);
}

// Whether a host may resize this editor by scaling what's in it: any without EDITOR_LIMITS, where sizes are pixels. On macOS they're points.
editor_scales_with_window :: (class: *Plugin_Class) -> bool #no_context {
    #if OS == .MACOS return false;
    return !editor_can_resize(class);
}

// The largest size in pixels within `w` by `h` that has the editor's shape, and the scale it means. What it gives, it gives again for
// itself: a host that asks twice gets one answer.
fit_window_size :: (class: *Plugin_Class, w: int, h: int) -> width: int, height: int, scale: float64 {
    lw, lh := editor_logical_size(class);
    // The longer side decides in whole pixels, and the other follows from it.
    long, short := lw, lh;
    long_max, short_max := w, h;
    if lh > lw { long, short = lh, lw; long_max, short_max = h, w; }
    n := clamp(long_max, cast(int) ceil(long * MIN_EDITOR_SCALE), cast(int) floor(long * MAX_EDITOR_SCALE));
    smallest := cast(int) ceil(long * MIN_EDITOR_SCALE);
    while n > smallest && cast(int) floor(short * (cast(float64) n / long) + 0.5) > short_max n -= 1;
    scale := cast(float64) n / long;
    other := cast(int) floor(short * scale + 0.5);
    if lh > lw return other, n, scale;
    return n, other, scale;
}

// The same for an open editor, whose own size is always one that it can have: at a scale such as 109/96 both sides are rounded by themselves,
// and the size may not be the one that its longer side gives.
fit_window_size :: (e: *Editor, w: int, h: int) -> width: int, height: int, scale: float64 {
    pw, ph := physical_size(e);
    if w == pw && h == ph return w, h, e.scale;
    width, height, scale := fit_window_size(e.class, w, h);
    return width, height, scale;
}

// The host gave the window this size in pixels: the contents scale to it, until the host says another scale or the user chooses one. Whether
// the editor could take exactly this size.
take_window_size :: (e: *Editor, w: int, h: int) -> exact: bool {
    fw, fh, scale := fit_window_size(e, w, h);
    pw, ph := physical_size(e);
    if fw != pw || fh != ph {
        e.window_sized = true;
        e.scale_source = .WINDOW;
        set_editor_scale(e, scale);
        render(e);
        resize_window(e);
    }
    return fw == w && fh == h;
}

// Draws the generic editor into `ui`'s canvas, handling this pass's input.
generic_editor :: (ui: *Ui, class: *Plugin_Class) {
    w, h := editor_logical_size(class);
    clear(ui.canvas, ui.theme.background);
    fill_rect_l(ui, 0, 0, xx w, HEADER_H, ui.theme.header);
    label(ui, PADDING, (HEADER_H - 8) / 2, class.info.name, ui.theme.text);
    vendor_w := label_width(ui, class.info.vendor);
    label(ui, w - PADDING - vendor_w, (HEADER_H - 8) / 2, class.info.vendor, ui.theme.dim_text);
    grouped := has_groups(class);
    i := 0;
    top := HEADER_H + 8;
    if class.presets.count {
        preset_selector(ui, PADDING, HEADER_H + 4, w - 2 * PADDING);
        top += PRESET_BAR_H;
    }
    group := "";
    first := true;
    for p, index: class.params {
        if p.flags & .HIDDEN continue;
        if grouped && (first || p.group != group) {
            // A new group starts a row of its own, under its heading.
            if i % MAX_COLUMNS != 0 top += CELL_H;
            i = 0;
            if p.group {
                label(ui, PADDING, top + 2, p.group, ui.theme.accent);
                top += GROUP_H;
            }
            group = p.group;
            first = false;
        }
        col := i % MAX_COLUMNS;
        row := i / MAX_COLUMNS;
        x := PADDING + col * CELL_W;
        y := top + row * CELL_H;
        if p.kind == .BOOL toggle(ui, index, x + (CELL_W - TOGGLE_W) / 2, y + 16);
        else knob(ui, index, x + (CELL_W - KNOB_SIZE) / 2, y);
        i += 1;
        if grouped && i == MAX_COLUMNS { top += CELL_H; i = 0; }
    }
}

// The common part of every format's editor: the canvas, the widgets' state, and what was last drawn.
Editor :: struct {
    instance: *Plugin_Instance;
    class: *Plugin_Class;
    ui: Ui;
    canvas: Canvas;
    scale: float64 = 1;
    scale_source: Scale_Source;     // who said the scale: see scale.jai
    host_scale: float64;            // what the host said, or 0
    window_sized: bool;             // the scale is the window's size: see [take_window_size]
    has_choice: bool;               // the user chose a scale in this editor, which then holds for it whatever the file says
    choice: float64;                // that one, or 0 for Automatic
    resized: (data: *void);         // optional: the scale changed the size; ask the host (ui.host.data)
    rendered: (data: *void);        // optional: called after each pass, on the main thread (ui.host.data)
    width: int;             // logical
    height: int;
    known_width: int;               // the instance's size when this editor last looked, to tell when a state brings another
    known_height: int;
    settled: bool;                  // the host has finished putting the editor's own view (AU) into a window that shows
    asked_width: float64 = -1;      // for [view_size_after]; -1 before any
    asked_height: float64 = -1;
    shown: [] float64;      // the values last drawn, to tell when the audio thread or host changed one
    shown_modulated: [] float64;    // and where the host's modulation had them
    preset_loads: int;      // the instance's count when last drawn, to tell when a host loaded a preset
    window: Native_Window;
    dirty: bool;
    clipboard: string;              // what was copied last, from plugin_heap: the window gives it to other programs while it's open
    clock: () -> s64;               // optional: milliseconds, for tooltips; a monotonic clock if null (tests set their own)
    keys_from_host: bool;           // the host gives keys itself (VST3's onKeyDown): the window doesn't take the keyboard
    has_keyboard: bool;             // the window asked the platform for the keyboard, for typing
}

// A new editor at `scale` (1 for a normal screen, 2 for HiDPI). Release it with [destroy_editor].
create_editor :: (instance: *Plugin_Instance, host: Editor_Host, scale: float64 = 1) -> *Editor {
    e := New(Editor,, plugin_heap());
    e.instance = instance;
    e.class = instance.class;
    e.ui.params = e.class.params;
    e.ui.presets = e.class.presets;
    e.ui.instance = instance;
    e.preset_loads = instance.preset_loads;
    e.ui.host = host;
    e.shown = NewArray(e.class.params.count, float64,, plugin_heap());
    e.shown_modulated = NewArray(e.class.params.count, float64,, plugin_heap());
    e.ui.glyphs = make_glyph_cache(font_noto_sans());
    e.ui.glyphs.allocator = plugin_heap();
    e.ui.editor = e;
    set_editor_scale(e, scale);
    return e;
}

destroy_editor :: (e: *Editor) {
    if !e return;
    close_window(e);
    push_allocator(plugin_heap());
    free_canvas(*e.canvas);
    free_glyph_cache(*e.ui.glyphs);
    free(e.clipboard);
    array_free(e.shown);
    array_free(e.shown_modulated);
    free(e);
}

MIN_EDITOR_SCALE :: 0.5;
MAX_EDITOR_SCALE :: 4.0;

// Changes the scale, which resizes the canvas: a host calls this for a HiDPI screen.
set_editor_scale :: (e: *Editor, scale: float64) {
    e.scale = clamp(scale, MIN_EDITOR_SCALE, MAX_EDITOR_SCALE);
    if !e.width {
        e.width, e.height = instance_editor_size(e.instance);
        e.known_width, e.known_height = e.width, e.height;
    }
    make_editor_canvas(e);
}

make_editor_canvas :: (e: *Editor) {
    pw, ph := physical_size(e);
    e.ui.width = e.width;
    e.ui.height = e.height;
    push_allocator(plugin_heap());
    free_canvas(*e.canvas);
    e.canvas = make_canvas(pw, ph);
    e.ui.canvas = *e.canvas;
    e.ui.scale = e.scale;
    e.dirty = true;
}

physical_size :: (e: *Editor) -> int, int {
    return cast(int) floor(e.width * e.scale + 0.5), cast(int) floor(e.height * e.scale + 0.5);
}

// Runs one pass: input `event` (or none) and a full redraw.
render :: (e: *Editor, event: *Ui_Event = null) {
    // A state that loaded may hold another size.
    w, h := instance_editor_size(e.instance);
    if w != e.known_width || h != e.known_height {
        e.known_width, e.known_height = w, h;
        e.width, e.height = w, h;
        e.asked_width, e.asked_height = -1, -1;
        make_editor_canvas(e);
        resize_window(e);
        if e.resized e.resized(e.ui.host.data);
    }
    // A host loaded a preset: a drag going on must stop, or its next move would overwrite what the host just set.
    if e.preset_loads != e.instance.preset_loads {
        e.preset_loads = e.instance.preset_loads;
        e.ui.chosen_preset = -1;
        e.ui.preset_list.open = false;
        end_drag(*e.ui);
    }
    e.ui.now_ms = ifx e.clock then e.clock() else to_milliseconds(current_time_monotonic());
    begin_pass(*e.ui, event);
    if e.class.editor e.class.editor(e.instance.user, *e.ui);
    else generic_editor(*e.ui, e.class);
    end_pass(*e.ui);
    // The keyboard's focus moved, or typing ended, in a way that the widgets drawn before it didn't see: once more with no input, so it
    // shows and the field hears how it ended. What this pass's key did stands.
    for 1..2 {
        if !e.ui.keyboard.again break;
        used := e.ui.key_used;
        begin_pass(*e.ui, null);
        if e.class.editor e.class.editor(e.instance.user, *e.ui);
        else generic_editor(*e.ui, e.class);
        end_pass(*e.ui);
        e.ui.key_used = used;
    }
    e.ui.keyboard.again = false;
    if editor_wants_keyboard(e) != e.has_keyboard {
        e.has_keyboard = !e.has_keyboard;
        if !e.keys_from_host window_keyboard(e, e.has_keyboard);
    }
    #if OS != .MACOS if scale_menu_pass(e) return;      // a scale was chosen, and the editor drawn at it
    for * e.shown { it.* = e.ui.host.value(e.ui.host.data, it_index); e.shown_modulated[it_index] = modulated_value(*e.ui, it_index); }
    e.dirty = e.ui.redraw_again;
    if e.rendered e.rendered(e.ui.host.data);
}

// Copies `text` to the clipboard: the editor keeps it, and its window offers it to other programs (X11's CLIPBOARD
// selection while the editor is open; Windows' clipboard).
set_clipboard :: (e: *Editor, text: string) {
    free(e.clipboard,, plugin_heap());
    e.clipboard = copy_string(text,, plugin_heap());
    window_set_clipboard(e);
}

// The clipboard's text, if it can be had at once (Windows, the editor's own copy, or no window). Otherwise it's asked
// for, and comes later as a TEXT event.
get_clipboard :: (e: *Editor) -> string, now: bool {
    text, now := window_get_clipboard(e);
    return text, now;
}

// Whether a value changed since the last pass, from automation or the host, so the editor should redraw.
values_changed :: (e: *Editor) -> bool {
    w, h := instance_editor_size(e.instance);
    if w != e.known_width || h != e.known_height return true;
    if e.preset_loads != e.instance.preset_loads return true;
    for e.shown if it != e.ui.host.value(e.ui.host.data, it_index) || e.shown_modulated[it_index] != modulated_value(*e.ui, it_index) return true;       // no NaN: values are clamped
    return false;
}
