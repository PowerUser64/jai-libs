// The keyboard: keys and typed text reach the widget that has the keyboard (the focus), and a key that no widget uses
// goes back to the host, so its shortcuts (space for play, and the rest) keep working while an editor is open.
//
// Only two things take the keyboard: a text field that's clicked (or a value being typed), and Tab, which moves it from
// control to control in the order they're drawn (Shift-Tab back). A click elsewhere gives it up, as Escape does. A
// knob or slider with the keyboard moves with the arrow keys (one step, or 1% of its travel), Page Up and Page Down
// (ten of those), Home and End (its ends) and Delete (its default); Enter opens the box to type its value; a switch
// flips with Space or Enter. Each is one gesture for the host.

Key :: enum u16 {
    NONE :: 0;
    BACKSPACE :: 8;
    TAB :: 9;
    ENTER :: 13;
    ESCAPE :: 27;
    SPACE :: 32;
    // The digits and letters are their ASCII codes: `cast(Key) #char "A"`, whatever the shift and layout made of them.
    DELETE :: 127;
    LEFT :: 0x100;
    RIGHT;
    UP;
    DOWN;
    HOME;
    END;
    PAGE_UP;
    PAGE_DOWN;
    INSERT;
    F1 :: 0x110; F2; F3; F4; F5; F6; F7; F8; F9; F10; F11; F12;
    OTHER :: 0xFFFF;    // one this library doesn't name: it only ever goes back to the host
}

Key_Modifiers :: enum_flags u8 {
    SHIFT;
    CONTROL;
    ALT;        // Option on macOS
    SUPER;      // Command on macOS, the Windows key elsewhere
}

// The modifier of shortcuts such as copy and paste: Command on macOS, Control elsewhere.
#if OS == .MACOS SHORTCUT_MODIFIER :: Key_Modifiers.SUPER;
else             SHORTCUT_MODIFIER :: Key_Modifiers.CONTROL;

// The letter or digit key `c`, as a Key.
key_of :: (c: u8) -> Key {
    if c >= #char "a" && c <= #char "z" c -= 32;
    return cast(Key) c;
}

// The keyboard focus's id for parameter `index`'s control.
param_focus_id :: (index: int) -> u64 { return cast(u64) index + 1; }

// A control that can have the keyboard: call it once a pass, in drawing order, with an id of its own (a text field's
// address, or [param_focus_id]). Tab moves through them in that order. `can` false leaves it out, as for a read-only
// parameter. Returns whether it has the keyboard now.
focusable :: (ui: *Ui, id: u64, can := true) -> bool {
    k := *ui.keyboard;
    if !can || !id return false;
    if k.tab != 0 && !k.tab_done {
        if k.tab > 0 {
            if k.take_next { ui.keyboard.focus = id; k.take_next = false; k.tab_done = true; }
            else if k.focus == id k.take_next = true;
        } else if k.focus == id && k.previous {
            k.focus = k.previous;
            k.tab_done = true;
            k.again = true;     // the one before was drawn without its ring
        }
    }
    if !k.first k.first = id;
    k.previous = id;
    k.last = id;
    if k.focus == id k.focus_seen = true;
    return k.focus == id;
}

// Whether the control `id` should show that it has the keyboard: it has, and it got it by Tab.
focus_ring_shown :: (ui: *Ui, id: u64) -> bool {
    return ui.keyboard.focus == id && ui.keyboard.from_tab;
}

// Takes the keyboard for `id` now, as a text field does when it's clicked, or gives it up with 0.
set_focus :: (ui: *Ui, id: u64, from_tab := false) {
    ui.keyboard.focus = id;
    ui.keyboard.from_tab = from_tab;
}

draw_focus_ring :: (ui: *Ui, x: float64, y: float64, w: float64, h: float64) {
    s := ui.scale;
    stroke_rounded_rect(ui.canvas, x * s, y * s, w * s, h * s, 4 * s, 1.5 * s, ui.theme.accent);
}

// --- For the formats and windows: a key or text from the platform or host, as one pass. Whether a widget used it: if
// not, the host should have it.

editor_key :: (e: *Editor, down: bool, key: Key, modifiers: Key_Modifiers, text := "", time_ms: s64 = 0) -> used: bool {
    ev: Ui_Event;
    ev.kind = ifx down then Ui_Event_Kind.KEY_DOWN else .KEY_UP;
    ev.key = key;
    ev.modifiers = modifiers;
    ev.text = text;
    ev.time_ms = time_ms;
    render(e, *ev);
    return e.ui.key_used;
}

editor_text :: (e: *Editor, text: string) -> used: bool {
    if !text return false;
    ev: Ui_Event;
    ev.kind = .TEXT;
    ev.text = text;
    render(e, *ev);
    return e.ui.key_used;
}

// A key as VST3's IPlugView::onKeyDown gives it: `key` the character (UTF-16, 0 for none), `code` a VirtualKeyCodes
// value for keys that aren't characters, and `modifiers` KeyModifier bits (pluginterfaces/gui/iplugview.h and
// keycodes.h: shift 1, alternate 2, command 4, which is Ctrl on Windows and Linux, control 8, macOS's Ctrl). The text
// it types, in temporary storage.
key_from_vst3 :: (key: u16, code: s16, modifiers: s16) -> Key, Key_Modifiers, text: string {
    m: Key_Modifiers;
    if modifiers & 1 m |= .SHIFT;
    if modifiers & 2 m |= .ALT;
    if modifiers & 4 m |= SHORTCUT_MODIFIER;
    if modifiers & 8 m |= .CONTROL;
    k := Key.NONE;
    if code == {
        case 1;  k = .BACKSPACE;    // KEY_BACK
        case 2;  k = .TAB;
        case 4;  k = .ENTER;        // KEY_RETURN
        case 6;  k = .ESCAPE;
        case 7;  k = .SPACE;
        case 9;  k = .END;
        case 10; k = .HOME;
        case 11; k = .LEFT;
        case 12; k = .UP;
        case 13; k = .RIGHT;
        case 14; k = .DOWN;
        case 15; k = .PAGE_UP;
        case 16; k = .PAGE_DOWN;
        case 19; k = .ENTER;        // KEY_ENTER, the keypad's
        case 21; k = .INSERT;
        case 22; k = .DELETE;
    }
    if code >= 24 && code <= 33 k = cast(Key) (#char "0" + code - 24);        // KEY_NUMPAD0 to 9
    if code >= 40 && code <= 51 k = cast(Key) (cast(s64) Key.F1 + code - 40);  // KEY_F1 to F12
    c := cast(u32) key;
    if k == .NONE {
        if code != 0 k = .OTHER;
        else if c == 0x20 k = .SPACE;
        else if (c >= #char "0" && c <= #char "9") || (c >= #char "A" && c <= #char "Z") || (c >= #char "a" && c <= #char "z") k = key_of(cast(u8) c);
        else if c k = .OTHER;
    }
    if !c && code >= 24 && code <= 33 c = cast(u32) (#char "0" + code - 24);
    // The keypad's operators and point (KEY_MULTIPLY 34, ADD 35, SUBTRACT 37, DECIMAL 38, DIVIDE 39) type what's on them,
    // or the character the host gives; KEY_SEPARATOR (36) only the host's.
    keypad_sign := code >= 34 && code <= 39;
    if !c && keypad_sign && code != 36 c = "*+?-./"[code - 34];
    if !c && k == .SPACE c = #char " ";
    text := "";
    shortcut := (m & (.CONTROL | .SUPER)) && !(m & .ALT);       // AltGr is Ctrl and Alt: it still types
    if c >= 0x20 && c != 0x7F && !(c >= 0xD800 && c <= 0xDFFF) && !shortcut && (code == 0 || k == .SPACE || (code >= 24 && code <= 33) || keypad_sign) {
        buffer := cast(*u8) talloc(4);
        n := utf8_encode(c, buffer);
        text = .{n, buffer};
    }
    return k, m, text;
}

// The host gives the keys from now on (VST3's onKeyDown): the editor's window doesn't take the keyboard or read its own.
editor_keys_from_host :: (e: *Editor) {
    if e.keys_from_host return;
    e.keys_from_host = true;
    if e.has_keyboard window_keyboard(e, false);
    window_keys_from_host(e);
}

// Whether the editor wants the platform's keyboard focus: something is being typed.
editor_wants_keyboard :: (e: *Editor) -> bool {
    return e.ui.edit.id != 0;
}

// --- The library's own part of each pass

Keyboard_State :: struct {
    focus: u64;             // the control with the keyboard, or 0
    from_tab: bool;         // it came by Tab: show it
    tab: s8;                // this pass's Tab: 1 forward, -1 back
    tab_done: bool;
    take_next: bool;
    first: u64;             // the first, the last and the latest focusable control of this pass
    last: u64;
    previous: u64;
    focus_seen: bool;       // the focused control was drawn in this pass
    again: bool;            // the focus moved in a way that needs another pass to draw
    used_downs: [8] Key;    // keys whose latest down a widget used, so their up is used too
    down_key: Key;          // this pass's key down, or NONE
}

#scope_module

begin_keyboard_pass :: (ui: *Ui, event: *Ui_Event) {
    k := *ui.keyboard;
    ui.key = .NONE;
    ui.typed = "";
    ui.key_used = false;
    k.tab = 0;
    k.tab_done, k.take_next, k.focus_seen, k.again = false;
    k.first, k.last, k.previous = 0;
    k.down_key = .NONE;
    if !event return;
    ui.modifiers = event.modifiers;
    if event.kind == {
        case .KEY_DOWN;
            k.down_key = event.key;
            ui.key = event.key;
            ui.typed = event.text;
            if event.key == .TAB && !(event.modifiers & (.CONTROL | .ALT | .SUPER)) {
                k.tab = ifx event.modifiers & .SHIFT then cast(s8) -1 else 1;
                ui.key = .NONE;     // Tab is the focus's, not a widget's, unless a text field takes it (which ends its typing)
                k.from_tab = true;
            }
        case .KEY_UP;
            // Used if its down was.
            for * k.used_downs if it.* == event.key && event.key != .NONE { it.* = .NONE; ui.key_used = true; break; }
        case .TEXT;
            ui.typed = event.text;
        case .FOCUS_OUT;
            // The window lost the keyboard: typing finishes, and nothing has it.
            if ui.edit.id end_edit(ui, .DONE);
            k.focus = 0;
        case .PRESS; #through;
        case .MENU;
            // A click takes the keyboard from a control that had it by Tab; a text field clicked takes it in its pass.
            if k.focus && !ui.edit.id { k.focus = 0; k.from_tab = false; }
    }
}

end_keyboard_pass :: (ui: *Ui) {
    k := *ui.keyboard;
    if k.tab != 0 {
        if !k.tab_done {
            // Past the last (or before the first), or nothing had the keyboard: round to the other end.
            k.focus = ifx k.tab > 0 then k.first else k.last;
            k.again = true;
        }
        // Tab is used while there's something to move to; with none it's the host's.
        if k.first { ui.key_used = true; k.from_tab = true; }
    } else if k.focus && !k.focus_seen && !ui.edit.id {
        k.focus = 0;        // its control wasn't drawn: it's gone
    }
    if ui.key == .ESCAPE && !ui.key_used && k.focus {
        k.focus = 0;
        ui.key_used = true;
        k.again = true;
    }
    // Each key down decides its up: the latest down of a key counts, whatever came of one whose up went elsewhere (the
    // pointer left, the focus moved) or of a host's repeats.
    if k.down_key != .NONE {
        for * k.used_downs if it.* == k.down_key it.* = .NONE;
        if ui.key_used for * k.used_downs if it.* == .NONE { it.* = k.down_key; break; }
    }
    if k.again ui.redraw_again = true;
}

// The arrows, Page Up and Down, Home, End, Delete and Enter on a parameter's control with the keyboard.
param_keys :: (ui: *Ui, index: int) -> bool {
    if ui.key == .NONE || ui.key_used return false;
    if ui.modifiers & (.CONTROL | .ALT | .SUPER) return false;
    p := ui.params[index];
    h := ui.host;
    current := h.value(h.data, index);
    step :: (p: Param_Info, current: float64, n: float64) -> float64 {
        if p.flags & .STEPPED return clamp_param(p, current + n);
        return plain(p, normalized(p, current) + n * KEY_STEP);
    }
    v: float64;
    if ui.key == {
        case .UP; #through;
        case .RIGHT;     v = step(p, current, 1);
        case .DOWN; #through;
        case .LEFT;      v = step(p, current, -1);
        case .PAGE_UP;   v = step(p, current, 10);
        case .PAGE_DOWN; v = step(p, current, -10);
        case .HOME;      v = p.min;
        case .END;       v = p.max;
        case .DELETE; #through;
        case .BACKSPACE; v = p.default_value;
        case .ENTER;
            ui.key_used = true;
            open_value_entry(ui, index);
            return false;
        case; return false;
    }
    ui.key_used = true;
    if v == current return false;      // no NaN: both are clamped values
    h.begin_edit(h.data, index);
    h.perform_edit(h.data, index, v);
    h.end_edit(h.data, index);
    return true;
}

KEY_STEP :: 0.01;   // of the travel, an arrow key, for continuous parameters
