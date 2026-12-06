// The editor every plugin gets: a header with its name, then a knob for each parameter (a switch for each bool),
// in rows of up to four. A plugin can draw its own layout instead, with the same widgets: see [Plugin_Class.editor].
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
    return cast(int) (columns * CELL_W + 2 * PADDING), cast(int) (HEADER_H + rows * CELL_H + PADDING);
}

// Draws the generic editor into `ui`'s canvas, handling this pass's input.
generic_editor :: (ui: *Ui, class: *Plugin_Class) {
    w, h := editor_logical_size(class);
    clear(ui.canvas, ui.theme.background);
    fill_rect_l(ui, 0, 0, xx w, HEADER_H, ui.theme.header);
    label(ui, PADDING, (HEADER_H - 8) / 2, class.info.name, ui.theme.text);
    vendor_w := label_width(ui, class.info.vendor);
    label(ui, w - PADDING - vendor_w, (HEADER_H - 8) / 2, class.info.vendor, ui.theme.dim_text);
    i := 0;
    for p, index: class.params {
        if p.flags & .HIDDEN continue;
        col := i % MAX_COLUMNS;
        row := i / MAX_COLUMNS;
        x := PADDING + col * CELL_W;
        y := HEADER_H + 8 + row * CELL_H;
        if p.kind == .BOOL toggle(ui, index, x + (CELL_W - TOGGLE_W) / 2, y + 16);
        else knob(ui, index, x + (CELL_W - KNOB_SIZE) / 2, y);
        i += 1;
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
    resized: (data: *void);         // optional: the system's scale changed the size; ask the host (ui.host.data)
    width: int;             // logical
    height: int;
    shown: [] float64;      // the values last drawn, to tell when the audio thread or host changed one
    window: Native_Window;
    dirty: bool;
}

// A new editor at `scale` (1 for a normal screen, 2 for HiDPI). Release it with [destroy_editor].
create_editor :: (instance: *Plugin_Instance, host: Editor_Host, scale: float64 = 1) -> *Editor {
    e := New(Editor,, plugin_heap());
    e.instance = instance;
    e.class = instance.class;
    e.ui.params = e.class.params;
    e.ui.host = host;
    e.shown = NewArray(e.class.params.count, float64,, plugin_heap());
    e.ui.glyphs = make_glyph_cache(font_noto_sans());
    e.ui.glyphs.allocator = plugin_heap();
    set_editor_scale(e, scale);
    return e;
}

destroy_editor :: (e: *Editor) {
    if !e return;
    close_window(e);
    push_allocator(plugin_heap());
    free_canvas(*e.canvas);
    free_glyph_cache(*e.ui.glyphs);
    array_free(e.shown);
    free(e);
}

// Changes the scale, which resizes the canvas: a host calls this for a HiDPI screen.
set_editor_scale :: (e: *Editor, scale: float64) {
    e.scale = clamp(scale, 0.5, 4.0);
    e.width, e.height = editor_logical_size(e.class);
    pw, ph := physical_size(e);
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
    begin_pass(*e.ui, event);
    if e.class.editor e.class.editor(e.instance.user, *e.ui);
    else generic_editor(*e.ui, e.class);
    end_pass(*e.ui);
    for * e.shown it.* = e.ui.host.value(e.ui.host.data, it_index);
    e.dirty = false;
}

// Whether a value changed since the last pass, from automation or the host, so the editor should redraw.
values_changed :: (e: *Editor) -> bool {
    for e.shown if it != e.ui.host.value(e.ui.host.data, it_index) return true;
    return false;
}
