// Text entry: a one-line field with a cursor, a selection, and the clipboard, and the box in which a parameter's value
// is typed. The text is UTF-8; the cursor moves by code point. A field's text lives in the caller's Text_Field, and
// how it's being edited (one field at a time) in the Ui.
//
// In a field being typed into: Left and Right move (with Shift, select), Home and End go to the ends, Backspace and
// Delete remove a character or the selection, Ctrl-A (Command-A) selects all, Ctrl-C, Ctrl-X and Ctrl-V copy, cut
// and paste, Enter finishes, Escape puts the text back as it was and finishes, Tab finishes and moves on. A click
// places the cursor, a drag selects, a double click selects all, and a click outside finishes.

TEXT_FIELD_CAPACITY :: 256;     // bytes of UTF-8
TEXT_FIELD_H :: 18.0;
VALUE_ENTRY_H :: TEXT_FIELD_H;

Text_Field :: struct {
    bytes: [TEXT_FIELD_CAPACITY] u8;
    count: int;
}

text_of :: (f: *Text_Field) -> string {
    return .{f.count, f.bytes.data};
}

// Sets the text, cut at a whole character if it's longer than TEXT_FIELD_CAPACITY.
set_text :: (f: *Text_Field, text: string) {
    n := min(text.count, TEXT_FIELD_CAPACITY);
    while n > 0 && n < text.count && (text[n] & 0xC0) == 0x80 n -= 1;
    memcpy(f.bytes.data, text.data, n);
    f.count = n;
}

Text_Field_Result :: enum u8 {
    NONE;
    CHANGED;    // the text changed in this pass
    ENTERED;    // typing finished with Enter
    DONE;       // typing finished otherwise: Tab, a click elsewhere, or the window losing the keyboard
    CANCELLED;  // Escape: the text is back as it was
}

// A one-line text field `w` wide at (x, y), TEXT_FIELD_H high. `id` tells it from other fields, if `field` can move
// between passes; by default it's the field's address.
text_field :: (ui: *Ui, field: *Text_Field, x: float64, y: float64, w: float64, id: u64 = 0) -> Text_Field_Result {
    if !id id = cast(u64) field;
    e := *ui.edit;
    h := TEXT_FIELD_H;
    result := Text_Field_Result.NONE;
    if e.ended_id == id { result = e.ended_result; e.ended_id = 0; }
    inside := mouse_in(ui, x, y, w, h);
    focused := focusable(ui, id);
    editing := e.id == id;
    if focused && !editing {
        begin_edit(ui, field, id);      // reached by Tab, or given the keyboard: all of it selected, to type over
        editing = true;
    }
    if editing e.seen = true;
    text_x := x + 4;
    if ui.pressed && inside && !(editing && e.fresh) {
        if !editing {
            begin_edit(ui, field, id);
            set_focus(ui, id);
            editing = true;
        }
        at := position_at(ui, field, text_x - e.scroll, ui.mouse_x);
        if ui.double_clicked {
            e.anchor, e.cursor = 0, field.count;
        } else {
            e.cursor = at;
            if !(ui.modifiers & .SHIFT) e.anchor = at;
            e.selecting = true;
        }
    } else if ui.pressed && editing && !inside && !e.fresh {
        end_edit(ui, .DONE);
        e.ended_id = 0;     // heard now
        draw_field(ui, field, x, y, w, false);
        return .DONE;
    }
    if editing && e.selecting {
        if ui.mouse_down e.cursor = position_at(ui, field, text_x - e.scroll, ui.mouse_x);
        if ui.released e.selecting = false;
    }
    if editing {
        r := edit_keys(ui, field);
        if r != .NONE result = r;
        if r == .ENTERED || r == .CANCELLED { draw_field(ui, field, x, y, w, false); return r; }
    }
    draw_field(ui, field, x, y, w, editing);
    return result;
}

// The value of parameter `index` as text to type over, in a box that [param_control_overlay] draws in place of its
// value. What's typed is read as the parameter's own text (text_to_param: "-6 dB", "-6", an enum's name, "inf")
// when Enter is pressed; text it can't read leaves the box open, all selected. Escape closes it with no change, and
// finishing it otherwise with text it can't read closes it too.
open_value_entry :: (ui: *Ui, index: int) {
    if index < 0 || index >= ui.params.count || ui.params[index].flags & .READ_ONLY return;
    if ui.edit.id end_edit(ui, .DONE);
    ui.value_entry.index = index;
    set_text(*ui.value_entry.field, param_to_text(ui.params[index], ui.host.value(ui.host.data, index)));
    ui.value_entry.from_tab = ui.keyboard.from_tab && ui.keyboard.focus == param_focus_id(index);
    set_focus(ui, VALUE_ENTRY_ID, ui.keyboard.from_tab);
    ui.value_entry.opened = true;
}

// Draws the box for typing parameter `index`'s value at (x, y), `w` wide, if it's open, and applies what's typed.
// Returns whether it drew it: if not, draw the value there as usual.
param_control_overlay :: (ui: *Ui, index: int, x: float64, y: float64, w: float64) -> bool {
    v := *ui.value_entry;
    if v.index != index return false;
    v.seen = true;
    r := text_field(ui, *v.field, x, y, w, VALUE_ENTRY_ID);
    close :: () #expand {
        v.index = -1;
        // Opened from the keyboard, with Enter: the keyboard goes back to the control, for the next Tab or arrow.
        if v.from_tab && r != .DONE set_focus(ui, param_focus_id(index), true);
    }
    if r == .ENTERED || r == .DONE {
        value, ok := text_to_param(ui.params[index], text_of(*v.field));
        if ok {
            set_param(ui, index, value);
            close();
        } else if r == .ENTERED {
            set_focus(ui, VALUE_ENTRY_ID, ui.keyboard.from_tab);     // open again, all selected, for another try
            begin_edit(ui, *v.field, VALUE_ENTRY_ID);
        } else {
            close();
        }
    } else if r == .CANCELLED {
        close();
    }
    return true;
}

Value_Entry :: struct {
    index := -1;        // the parameter whose value is being typed, or -1
    field: Text_Field;
    seen: bool;         // drawn in this pass
    opened: bool;       // opened in this pass
    from_tab: bool;     // opened with Enter on a control that Tab reached
}

VALUE_ENTRY_ID :: 0xFFFF_FFFF_FFFF_FF01;

Text_Edit :: struct {
    id: u64;            // the field being typed into, or 0
    cursor: int;        // byte offsets into its text
    anchor: int;        // the selection's other end; the same as `cursor` when nothing is selected
    scroll: float64;    // logical pixels of text scrolled out on the left
    selecting: bool;    // a drag is selecting
    before: Text_Field; // its text when typing began, for Escape
    seen: bool;         // the field was drawn in this pass
    fresh: bool;        // typing began in this pass
    ended_id: u64;      // a field whose typing something else ended, and how: it hears at its next pass
    ended_result: Text_Field_Result;
}

// UTF-16 (up to a 0, if there is one) as UTF-8, in temporary storage: for Windows' clipboard. A lone surrogate is
// left out.
utf16_to_utf8 :: (units: [] u16) -> string {
    out := cast(*u8) talloc(units.count * 3);
    n := 0;
    i := 0;
    while i < units.count && units[i] != 0 {
        c := cast(u32) units[i];
        i += 1;
        if c >= 0xD800 && c <= 0xDBFF && i < units.count && units[i] >= 0xDC00 && units[i] <= 0xDFFF {
            c = 0x10000 + ((c - 0xD800) << 10) + ((cast(u32) units[i]) - 0xDC00);
            i += 1;
        }
        n += utf8_encode(c, out + n);      // 0 bytes for a lone surrogate
    }
    return .{n, out};
}

// UTF-8 as Latin-1, for X's STRING, in temporary storage; not ok if a character is past U+00FF.
utf8_to_latin1 :: (text: string) -> string, ok: bool {
    units := utf8_to_utf16(text);
    out := cast(*u8) talloc(units.count);
    n := 0;
    for units {
        if it == 0 break;
        if it > 0xFF return "", false;
        out[n] = cast(u8) it;
        n += 1;
    }
    return .{n, out}, true;
}

// UTF-8 as UTF-16 with a 0 at the end, in temporary storage. Bytes that aren't UTF-8 are left out.
utf8_to_utf16 :: (text: string) -> [] u16 {
    t := clean_utf8(text);
    out := NewArray(t.count + 1, u16,, temp);
    n := 0;
    i := 0;
    while i < t.count {
        b := t[i];
        len := ifx b < 0x80 then 1 else ifx b < 0xE0 then 2 else ifx b < 0xF0 then 3 else 4;
        c: u32 = ifx len == 1 then cast(u32) b else b & (cast(u8) 0xFF >> cast(u8) (len + 1));
        for 1..len - 1 c = (c << 6) | (t[i + it] & 0x3F);
        i += len;
        if c >= 0x10000 {
            out[n] = cast(u16) (0xD800 + ((c - 0x10000) >> 10));
            out[n + 1] = cast(u16) (0xDC00 + ((c - 0x10000) & 0x3FF));
            n += 2;
        } else {
            out[n] = cast(u16) c;
            n += 1;
        }
    }
    out[n] = 0;
    out.count = n + 1;
    return out;
}

#scope_module

// UTF-8: the start of the character before `at`, and the end of the one from it.
utf8_back :: (s: string, at: int) -> int {
    i := at - 1;
    while i > 0 && (s[i] & 0xC0) == 0x80 i -= 1;
    return max(i, 0);
}

utf8_forward :: (s: string, at: int) -> int {
    i := at + 1;
    while i < s.count && (s[i] & 0xC0) == 0x80 i += 1;
    return min(i, s.count);
}

// UTF-8 of code point `c` into `out` (4 bytes at least); its length, 0 for a surrogate or past U+10FFFF.
utf8_encode :: (c: u32, out: *u8) -> int {
    if c < 0x80 { out[0] = cast(u8) c; return 1; }
    if c < 0x800 { out[0] = cast(u8) (0xC0 | (c >> 6)); out[1] = cast(u8) (0x80 | (c & 0x3F)); return 2; }
    if c >= 0xD800 && c <= 0xDFFF return 0;
    if c < 0x10000 {
        out[0] = cast(u8) (0xE0 | (c >> 12)); out[1] = cast(u8) (0x80 | ((c >> 6) & 0x3F)); out[2] = cast(u8) (0x80 | (c & 0x3F));
        return 3;
    }
    if c <= 0x10FFFF {
        out[0] = cast(u8) (0xF0 | (c >> 18)); out[1] = cast(u8) (0x80 | ((c >> 12) & 0x3F));
        out[2] = cast(u8) (0x80 | ((c >> 6) & 0x3F)); out[3] = cast(u8) (0x80 | (c & 0x3F));
        return 4;
    }
    return 0;
}

// `text` with what a one-line field can't hold taken out: control characters, new lines, and bytes that aren't UTF-8.
// In temporary storage.
clean_typed_text :: (text: string) -> string {
    return clean_utf8(text, controls = false);
}

// `text` with bytes that aren't UTF-8 taken out (overlong forms, surrogates, past U+10FFFF, cut short), and with
// `controls` false the control characters too. In temporary storage.
clean_utf8 :: (text: string, controls := true) -> string {
    out := cast(*u8) talloc(text.count);
    n := 0;
    i := 0;
    while i < text.count {
        b := text[i];
        len := ifx b < 0x80 then 1 else ifx (b & 0xE0) == 0xC0 then 2 else ifx (b & 0xF0) == 0xE0 then 3 else ifx (b & 0xF8) == 0xF0 then 4 else 0;
        ok := len > 0 && i + len <= text.count;
        if ok for 1..len - 1 if (text[i + it] & 0xC0) != 0x80 ok = false;
        if ok && len >= 2 {
            // No overlong forms, surrogates or code points past U+10FFFF.
            c: u32 = b & (cast(u8) 0xFF >> cast(u8) (len + 1));
            for 1..len - 1 c = (c << 6) | (text[i + it] & 0x3F);
            min_for := u32.[0, 0, 0x80, 0x800, 0x10000];
            ok = c >= min_for[len] && c <= 0x10FFFF && !(c >= 0xD800 && c <= 0xDFFF);
        }
        if !ok { i += 1; continue; }
        if !controls && len == 1 && (b < 0x20 || b == 0x7F) { i += 1; continue; }
        memcpy(out + n, text.data + i, len);
        n += len;
        i += len;
    }
    return .{n, out};
}


begin_edit :: (ui: *Ui, field: *Text_Field, id: u64) {
    e := *ui.edit;
    if e.id && e.id != id end_edit(ui, .DONE);
    e.id = id;
    if e.ended_id == id e.ended_id = 0;     // a new start: how it ended before is old news
    e.before = field.*;
    e.anchor, e.cursor = 0, field.count;
    e.selecting = false;
    e.fresh = true;
    e.seen = true;
}

end_edit :: (ui: *Ui, result: Text_Field_Result) {
    e := *ui.edit;
    if !e.id return;
    e.ended_id = e.id;
    e.ended_result = result;
    if ui.keyboard.focus == e.id ui.keyboard.focus = 0;
    e.id = 0;
    e.selecting = false;
    ui.keyboard.again = true;
}

// What the pass's keys and text do to the field being typed into.
edit_keys :: (ui: *Ui, field: *Text_Field) -> Text_Field_Result {
    e := *ui.edit;
    text := text_of(field);
    changed := false;
    lo, hi := min(e.cursor, e.anchor), max(e.cursor, e.anchor);
    shortcut := (ui.modifiers & SHORTCUT_MODIFIER) != 0;
    remove_selection :: () #expand {
        if lo == hi return;
        memcpy(field.bytes.data + lo, field.bytes.data + hi, field.count - hi);
        field.count -= hi - lo;
        e.cursor, e.anchor = lo, lo;
        hi = lo;
        changed = true;
    }
    insert :: (t: string) #expand {
        remove_selection();
        room := TEXT_FIELD_CAPACITY - field.count;
        n := min(t.count, room);
        while n > 0 && n < t.count && (t[n] & 0xC0) == 0x80 n -= 1;
        if n <= 0 return;
        for < i: e.cursor..field.count - 1 field.bytes[i + n] = field.bytes[i];     // from the end, as they overlap
        memcpy(field.bytes.data + e.cursor, t.data, n);
        field.count += n;
        e.cursor += n;
        e.anchor = e.cursor;
        changed = true;
    }
    if ui.key != .NONE && !ui.key_used {
        used := true;
        text = text_of(field);
        if ui.key == {
            case .LEFT;
                if lo != hi && !(ui.modifiers & .SHIFT) e.cursor = lo; else e.cursor = utf8_back(text, e.cursor);
                if !(ui.modifiers & .SHIFT) e.anchor = e.cursor;
            case .RIGHT;
                if lo != hi && !(ui.modifiers & .SHIFT) e.cursor = hi; else e.cursor = utf8_forward(text, e.cursor);
                if !(ui.modifiers & .SHIFT) e.anchor = e.cursor;
            case .HOME; #through;
            case .UP;
                e.cursor = 0;
                if !(ui.modifiers & .SHIFT) e.anchor = e.cursor;
            case .END; #through;
            case .DOWN;
                e.cursor = field.count;
                if !(ui.modifiers & .SHIFT) e.anchor = e.cursor;
            case .BACKSPACE;
                if lo == hi && e.cursor > 0 { lo = utf8_back(text, e.cursor); hi = e.cursor; }
                remove_selection();
            case .DELETE;
                if lo == hi && e.cursor < field.count { lo = e.cursor; hi = utf8_forward(text, e.cursor); }
                remove_selection();
            case .ENTER;
                ui.key_used = true;
                end_edit(ui, .ENTERED);
                e.ended_id = 0;
                return .ENTERED;
            case .ESCAPE;
                ui.key_used = true;
                field.* = e.before;
                end_edit(ui, .CANCELLED);
                e.ended_id = 0;
                return .CANCELLED;
            case;
                used = false;
                if shortcut && !(ui.modifiers & .ALT) {
                    used = true;
                    if ui.key == {
                        case cast(Key) #char "A"; e.anchor, e.cursor = 0, field.count;
                        case cast(Key) #char "C"; if lo != hi copy_to_clipboard(ui, slice(text, lo, hi - lo));
                        case cast(Key) #char "X"; if lo != hi { copy_to_clipboard(ui, slice(text, lo, hi - lo)); remove_selection(); }
                        case cast(Key) #char "V";
                            pasted, now := paste_from_clipboard(ui);
                            if now insert(clean_typed_text(pasted));
                        case; used = false;
                    }
                } else if !(ui.modifiers & (.CONTROL | .SUPER)) {
                    used = true;    // a plain key is the field's, typing something or not
                }
        }
        if used ui.key_used = true;
    }
    if ui.typed && !(shortcut && !(ui.modifiers & .ALT) && ui.key != .NONE) {
        t := clean_typed_text(ui.typed);
        if t { insert(t); ui.key_used = true; }
    }
    return ifx changed then Text_Field_Result.CHANGED else .NONE;
}

// The byte offset in `field` nearest logical x `mx`, its text starting at `x0`.
position_at :: (ui: *Ui, field: *Text_Field, x0: float64, mx: float64) -> int {
    text := text_of(field);
    best := 0;
    best_d := abs(mx - x0);
    i := 0;
    while i < text.count {
        i = utf8_forward(text, i);
        d := abs(mx - (x0 + label_width(ui, slice(text, 0, i))));
        if d < best_d { best, best_d = i, d; }
    }
    return best;
}

draw_field :: (ui: *Ui, field: *Text_Field, x: float64, y: float64, w: float64, editing: bool) {
    s := ui.scale;
    h := TEXT_FIELD_H;
    fill_rounded_rect(ui.canvas, x * s, y * s, w * s, h * s, 3 * s, ifx editing then ui.theme.accent else ui.theme.track);
    fill_rounded_rect(ui.canvas, (x + 1) * s, (y + 1) * s, (w - 2) * s, (h - 2) * s, 2 * s, ui.theme.field);
    text := text_of(field);
    inner := w - 8;
    e := *ui.edit;
    scroll: float64 = 0;
    if editing {
        // Keep the cursor in view.
        cursor_x := label_width(ui, slice(text, 0, e.cursor));
        if cursor_x - e.scroll > inner e.scroll = cursor_x - inner;
        if cursor_x - e.scroll < 0 e.scroll = cursor_x;
        e.scroll = max(min(e.scroll, max(label_width(ui, text) - inner, cast(float64) 0)), cast(float64) 0);
        scroll = e.scroll;
    }
    set_clip(ui, x + 2, y + 1, w - 4, h - 2);
    tx := x + 4 - scroll;
    ty := y + (h - 8) / 2 - 1;
    if editing {
        lo, hi := min(e.cursor, e.anchor), max(e.cursor, e.anchor);
        if lo != hi {
            x0 := tx + label_width(ui, slice(text, 0, lo));
            x1 := tx + label_width(ui, slice(text, 0, hi));
            fill_rect_l(ui, x0, y + 3, x1 - x0, h - 6, ui.theme.selection);
        }
    }
    label(ui, tx, ty, text, ui.theme.text);
    if editing {
        cx := tx + label_width(ui, slice(text, 0, e.cursor));
        fill_rect_l(ui, cx, y + 3, 1, h - 6, ui.theme.text);
    }
    clear_clip(ui);
}

// After the widgets: typing that lost its field or its keyboard ends.
end_text_pass :: (ui: *Ui) {
    e := *ui.edit;
    if e.id && (!e.seen || ui.keyboard.focus != e.id) end_edit(ui, .DONE);
    if ui.value_entry.index >= 0 && !ui.value_entry.seen && !ui.value_entry.opened ui.value_entry.index = -1;
    e.seen = false;
    e.fresh = false;
    ui.value_entry.seen = false;
    ui.value_entry.opened = false;
}

copy_to_clipboard :: (ui: *Ui, text: string) {
    if ui.editor set_clipboard(ui.editor, text);
}

// The clipboard's text if it's here now; otherwise it's asked for, and comes as typed text in a later pass.
paste_from_clipboard :: (ui: *Ui) -> string, now: bool {
    if !ui.editor return "", false;
    text, now := get_clipboard(ui.editor);
    return text, now;
}
