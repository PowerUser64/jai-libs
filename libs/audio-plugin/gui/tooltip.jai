// Tooltips: text that shows once the pointer has rested on a control for TOOLTIP_DELAY_MS. A parameter's control
// shows its name and value ("Gain: -6.00 dB") by itself; a control of the plugin's own asks for one with [tooltip].
// A press hides it until the pointer leaves the control. `ui.tooltips = false` turns them off.

TOOLTIP_DELAY_MS :: 600;

// A tooltip for the rectangle (x, y, w, h) of a control of the plugin's own.
tooltip :: (ui: *Ui, x: float64, y: float64, w: float64, h: float64, text: string) {
    inside := mouse_in(ui, x, y, w, h);
    q :: (v: float64) -> u64 { return (cast,no_check(u64) (cast(s64) floor(v * 4))) & 0xFFFF; }
    id := (q(x) << 48) | (q(y) << 32) | (q(w) << 16) | q(h) | 0x8000_0000_0000_0000;
    tooltip(ui, inside, id, text);
}

// The tooltip of control `id` if `hovered`: what the widgets call.
tooltip :: (ui: *Ui, hovered: bool, id: u64, text: string) {
    if !hovered || !ui.tooltips return;
    t := *ui.tips;
    t.candidate = id;
    n := min(text.count, t.text.count);
    memcpy(t.text.data, text.data, n);
    t.count = n;
}

// What a parameter's control shows: "Name: value".
param_tooltip :: (ui: *Ui, index: int) -> string {
    p := ui.params[index];
    return tprint("%: %", p.name, param_to_text(p, ui.host.value(ui.host.data, index)));
}

Tooltip_State :: struct {
    id: u64;                // the control the pointer rests on, or 0
    since_ms: s64;          // when it came to rest there
    hidden: bool;           // a press hid it until the pointer leaves
    candidate: u64;         // this pass's
    text: [200] u8;
    count: int;
    shown: bool;            // drawn in the last pass
}

#scope_module

begin_tooltip_pass :: (ui: *Ui, event: *Ui_Event) {
    t := *ui.tips;
    t.candidate = 0;
    if !event return;
    if event.kind == {
        case .MOVE;
            if !t.shown t.since_ms = ui.now_ms;     // the delay counts from the pointer's last move
        case .MENU; #through;
        case .WHEEL;
            t.hidden = true;        // as a press does: see [tooltip_pass]
    }
}

tooltip_pass :: (ui: *Ui) {
    t := *ui.tips;
    if t.candidate != t.id {
        t.id = t.candidate;
        t.since_ms = ui.now_ms;
        t.hidden = false;
    }
    t.shown = false;
    if ui.mouse_down t.hidden = true;      // a press or a drag hides it
    if !t.id || t.hidden || !t.count || ui.preset_list.open || ui.scale_menu.open return;
    if ui.now_ms - t.since_ms < TOOLTIP_DELAY_MS {
        request_redraw(ui);     // to show it when the time comes, with no input
        return;
    }
    text: string = .{t.count, t.text.data};
    w := label_width(ui, text) + 12;
    h: float64 = 18;
    x := clamp(ui.mouse_x + 2, cast(float64) 0, max(ui.width - w, cast(float64) 0));
    y := ui.mouse_y + 20;
    if y + h > cast(float64) ui.height y = ui.mouse_y - h - 6;
    y = max(y, cast(float64) 0);
    s := ui.scale;
    fill_rounded_rect(ui.canvas, x * s, y * s, w * s, h * s, 3 * s, ui.theme.tooltip);
    label(ui, x + 6, y + (h - 8) / 2 - 1, text, ui.theme.tooltip_text);
    t.shown = true;
}
