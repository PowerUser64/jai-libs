// The keyboard, text entry and tooltips with no window (gui/keys.jai, gui/text_field.jai, gui/tooltip.jai): event
// sequences through the editor, as a window or a host would send them, against values worked out by hand. The same
// through real X11 windows and VST3's onKeyDown are in tests/gui_keys_x11.jai.

NO_MODIFIERS :: cast(Key_Modifiers) 0;

press_key :: (e: *Editor, k: Key, modifiers := NO_MODIFIERS, text := "") -> used: bool {
    down := editor_key(e, true, k, modifiers, text);
    up := editor_key(e, false, k, modifiers);
    if down != up expect(false, tprint("the up of % was % and its down %", k, up, down));
    return down;
}

type_text :: (e: *Editor, text: string) -> used: bool { return editor_text(e, text); }

press_with :: (e: *Editor, x: float64, y: float64, modifiers: Key_Modifiers, time := 0) {
    ev := Ui_Event.{kind = .PRESS, x = x, y = y, time_ms = time, modifiers = modifiers};
    render(e, *ev);
}

focus_of :: (e: *Editor) -> int { return cast(int) e.ui.keyboard.focus - 1; }     // the parameter index, or -1

// Gui_Tester's visible controls, in drawing order: Gain, Mix, Shape, Steps (knobs), Enabled (a switch), Meter
// (read-only, so left out). Gain is -60 to 12 dB (72), default -6.
tab_moves_through_the_controls_and_round :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    render(e);
    expect_equal(focus_of(e), -1);
    expect(press_key(e, .TAB), "Tab wasn't used");
    expect_equal(focus_of(e), 0);
    press_key(e, .TAB);
    expect_equal(focus_of(e), 1);
    press_key(e, .TAB, .SHIFT);
    expect_equal(focus_of(e), 0);
    press_key(e, .TAB, .SHIFT);     // back from the first: the last, Enabled; Meter is read-only
    expect_equal(focus_of(e), 4);
    press_key(e, .TAB);             // on from the last: the first
    expect_equal(focus_of(e), 0);
    for 1..4 press_key(e, .TAB);
    expect_equal(focus_of(e), 4);
    // Escape gives the keyboard up, and is the host's when nothing has it.
    expect(press_key(e, .ESCAPE), "Escape with a focus wasn't used");
    expect_equal(focus_of(e), -1);
    expect(!press_key(e, .ESCAPE), "Escape with no focus was used");
    // A click anywhere gives it up too.
    press_key(e, .TAB);
    press(e, 300, 20);
    release(e, 300, 20);
    expect_equal(focus_of(e), -1);
} @test

// With no focus, keys are the host's: Space (play), letters, arrows, Delete.
keys_are_the_hosts_unless_a_control_uses_them :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    for Key.[.SPACE, .UP, .DELETE, .ENTER, cast(Key) #char "S", .F5] expect(!press_key(e, it, NO_MODIFIERS, ifx it == .SPACE then " " else ""), tprint("% was used", it));
    expect(!press_key(e, key_of(#char "S"), .CONTROL), "Ctrl-S was used");
    expect_equal(host.log.count, 0);
    // A knob with the keyboard uses the arrows and so on, and not Space, letters or Ctrl-S.
    press_key(e, .TAB);
    expect(!press_key(e, .SPACE, NO_MODIFIERS, " "), "a knob used Space");
    expect(!press_key(e, key_of(#char "S"), .CONTROL), "a knob used Ctrl-S");
    expect(press_key(e, .UP), "a knob didn't use Up");
    expect_equal(host.log.count, 3);
} @test

// 1% of the travel an arrow, 10% a page: Gain's 72 dB make 0.72 and 7.2 dB. Home and End go to the ends, Delete to
// the default. A stepped parameter moves a step. Each is one gesture.
arrow_keys_move_a_knob :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    press_key(e, .TAB);
    press_key(e, .UP);
    expect(below(abs(host.values[0] - -5.28), 1.0e-9), tprint("%", host.values[0]));
    expect(host.log.count == 3 && host.log[0] == "begin 0" && host.log[2] == "end 0", tprint("%", host.log));
    press_key(e, .PAGE_DOWN);
    expect(below(abs(host.values[0] - -12.48), 1.0e-9), tprint("%", host.values[0]));
    press_key(e, .LEFT);
    expect(below(abs(host.values[0] - -13.2), 1.0e-9), tprint("%", host.values[0]));
    press_key(e, .HOME);
    expect_equal(host.values[0], -60.0);
    press_key(e, .DOWN);          // at the end already: used, no edit
    expect_equal(host.values[0], -60.0);
    press_key(e, .END);
    expect_equal(host.values[0], 12.0);
    press_key(e, .DELETE);
    expect_equal(host.values[0], -6.0);
    // Steps (0 to 10, default 3) is the fourth.
    for 1..3 press_key(e, .TAB);
    expect_equal(focus_of(e), 3);
    press_key(e, .RIGHT);
    expect_equal(host.values[3], 4.0);
    press_key(e, .PAGE_UP);
    expect_equal(host.values[3], 10.0);
    // The switch flips with Space or Enter.
    press_key(e, .TAB);
    expect(press_key(e, .SPACE, NO_MODIFIERS, " "), "the switch didn't use Space");
    expect_equal(host.values[4], 0.0);
    press_key(e, .ENTER);
    expect_equal(host.values[4], 1.0);
} @test

// The latest down of a key decides whether its up is used: a used down whose up went elsewhere, or a host's repeats,
// don't make a later unused key's up the editor's.
a_key_up_follows_its_latest_down :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    press_key(e, .TAB);
    for 1..5 expect(editor_key(e, true, .UP, NO_MODIFIERS), "a repeated Up wasn't used");
    press_key(e, .ESCAPE);                                   // the Up's release never came
    expect(!editor_key(e, true, .UP, NO_MODIFIERS), "Up with nothing focused was used");
    expect(!editor_key(e, false, .UP, NO_MODIFIERS), "the up of an unused Up was taken for a used one's");
    expect(!editor_key(e, false, .UP, NO_MODIFIERS), "a second up was used");
} @test

// X's STRING target is Latin-1 (ICCCM).
latin1_for_x_strings :: (t: *Test) {
    text, ok := utf8_to_latin1("\xC3\xA9 x");
    expect(ok && text == "\xE9 x", tprint("% %", ok, cast([] u8) text));
    _, ok = utf8_to_latin1("\xE2\x82\xAC");
    expect(!ok, "the euro sign became Latin-1");
} @test

// The ring shows on the control that Tab reached: the generic editor with Gain's.
the_focus_ring_renders_the_golden_image :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    press_key(e, .TAB);
    expect_golden(e.canvas, "generic_editor_focus");
    press_key(e, .ESCAPE);
    expect_golden(e.canvas, "generic_editor");      // and goes with the focus
} @test

// What VST3's onKeyDown gives (pluginterfaces/gui/keycodes.h), as keys and text.
vst3_keys_are_read :: (t: *Test) {
    check :: (key: u16, code: s16, modifiers: s16, want: Key, want_modifiers: Key_Modifiers, want_text: string, loc := #caller_location) {
        k, m, text := key_from_vst3(key, code, modifiers);
        expect(k == want && m == want_modifiers && text == want_text, tprint("(%, %, %) gave % % \"%\"", key, code, modifiers, k, m, text), loc = loc);
    }
    check(0, 11, 0, .LEFT, NO_MODIFIERS, "");                  // KEY_LEFT
    check(0, 2, 1, .TAB, .SHIFT, "");               // KEY_TAB with kShiftKey
    check(0, 4, 0, .ENTER, NO_MODIFIERS, "");                  // KEY_RETURN
    check(0, 19, 0, .ENTER, NO_MODIFIERS, "");                 // KEY_ENTER, the keypad's
    check(0, 22, 0, .DELETE, NO_MODIFIERS, "");
    check(0, 1, 0, .BACKSPACE, NO_MODIFIERS, "");
    check(0, 6, 0, .ESCAPE, NO_MODIFIERS, "");
    check(0, 40, 0, .F1, NO_MODIFIERS, "");
    check(0, 9, 0, .END, NO_MODIFIERS, "");
    check(0, 10, 0, .HOME, NO_MODIFIERS, "");
    check(0, 12, 0, .UP, NO_MODIFIERS, "");
    check(0, 13, 0, .RIGHT, NO_MODIFIERS, "");
    check(0, 14, 0, .DOWN, NO_MODIFIERS, "");
    check(0, 15, 0, .PAGE_UP, NO_MODIFIERS, "");
    check(0, 16, 0, .PAGE_DOWN, NO_MODIFIERS, "");
    check(0, 21, 0, .INSERT, NO_MODIFIERS, "");
    check(0, 51, 0, .F12, NO_MODIFIERS, "");
    check(0, 37, 0, .OTHER, NO_MODIFIERS, "-");              // KEY_SUBTRACT, the keypad's minus
    check(0, 35, 0, .OTHER, NO_MODIFIERS, "+");              // KEY_ADD
    check(0, 38, 0, .OTHER, NO_MODIFIERS, ".");              // KEY_DECIMAL
    check(#char ",", 38, 0, .OTHER, NO_MODIFIERS, ",");      // a host's own character for it wins (a comma keypad)
    check(0, 36, 0, .OTHER, NO_MODIFIERS, "");               // KEY_SEPARATOR: only with the host's character
    check(0, 7, 0, .SPACE, NO_MODIFIERS, " ");                 // KEY_SPACE types a space
    check(#char " ", 0, 0, .SPACE, NO_MODIFIERS, " ");
    check(0, 26, 0, key_of(#char "2"), NO_MODIFIERS, "2");     // KEY_NUMPAD2
    check(#char "a", 0, 0, key_of(#char "A"), NO_MODIFIERS, "a");
    check(#char "A", 0, 1, key_of(#char "A"), .SHIFT, "A");
    check(#char "c", 0, 4, key_of(#char "C"), SHORTCUT_MODIFIER, "");      // kCommandKey: Ctrl-C, no text
    check(#char "@", 0, 6, .OTHER, SHORTCUT_MODIFIER | .ALT, "@");          // AltGr is Ctrl and Alt, and types
    check(0xE9, 0, 0, .OTHER, NO_MODIFIERS, "\xC3\xA9");       // é
    check(0x20AC, 0, 0, .OTHER, NO_MODIFIERS, "\xE2\x82\xAC"); // €
    check(0xD83D, 0, 0, .OTHER, NO_MODIFIERS, "");             // half a surrogate pair types nothing
} @test

#if OS == .LINUX {
    x11_keysyms_are_read :: (t: *Test) {
        expect(x_key(0xFF09) == .TAB && x_key(0xFE20) == .TAB && x_key(0xFF0D) == .ENTER && x_key(0xFF8D) == .ENTER);
        expect(x_key(0xFF51) == .LEFT && x_key(0xFF96) == .LEFT && x_key(0xFF55) == .PAGE_UP && x_key(0xFFFF) == .DELETE);
        expect(x_key(0x61) == key_of(#char "A") && x_key(0x41) == key_of(#char "A") && x_key(0x37) == key_of(#char "7") && x_key(0x20) == .SPACE);
        expect(x_key(0xFFBE) == .F1 && x_key(0xFFC9) == .F12 && x_key(0x2D) == .OTHER);
        expect_equal(keysym_character(0x61), cast(u32) 0x61);
        expect_equal(keysym_character(0xE9), cast(u32) 0xE9);            // eacute: Latin-1 is its own code
        expect_equal(keysym_character(0x10020AC), cast(u32) 0x20AC);     // a Unicode keysym
        expect_equal(keysym_character(0xFF51), cast(u32) 0);
        m := x_modifiers(1 | 4 | 8 | 0x40 | 2);      // Lock (2) isn't a modifier here
        expect(m == .SHIFT | .CONTROL | .ALT | .SUPER, tprint("%", m));
    } @test
}

// --- Text entry

Text_Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.gui-text", name = "Text", vendor = "jai-libs"};
    level: float = 0.5;       @Param(min=0,max=1)
    EDITOR_SIZE :: int.[200, 80];
    editor :: (t: *Text_Tester, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        r := text_field(ui, *test_field, 10, 10, 120);
        if r != .NONE array_add(*test_results, r);
        text_field(ui, *test_field_2, 10, 40, 120);
    }
    process :: (t: *Text_Tester, b: *Process_Block) {}
}

test_field: Text_Field;
test_field_2: Text_Field;
test_results: [..] Text_Field_Result;

field_text :: () -> string { return text_of(*test_field); }

// The 8x8 font, so a character is 8 logical pixels: the field's text starts at x 14, so character i at 14 + 8 i.
make_text_editor :: (class: *Plugin_Class, host: *Fake_Host) -> *Editor, *Plugin_Instance {
    test_field = .{};
    test_field_2 = .{};
    test_results.count = 0;
    test_results.allocator = temp;
    e, instance := make_test_editor(class, host);
    e.ui.text_style = .BITMAP;
    return e, instance;
}

typing_edits_the_text :: (t: *Test) {
    class := make_plugin_class(Text_Tester);
    host: Fake_Host;
    e, instance := make_text_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    expect(!type_text(e, "x"), "text with no field being typed into was used");
    press(e, 50, 15);
    release(e, 50, 15);
    expect(editor_wants_keyboard(e), "a clicked field didn't take the keyboard");
    expect(type_text(e, "abc"));
    expect_equal(field_text(), "abc");
    press_key(e, .LEFT);
    press_key(e, .LEFT);
    type_text(e, "X");
    expect_equal(field_text(), "aXbc");
    press_key(e, .END, .SHIFT);           // selects "bc"
    press_key(e, .BACKSPACE);
    expect_equal(field_text(), "aX");
    press_key(e, .HOME);
    press_key(e, .DELETE);
    expect_equal(field_text(), "X");
    // By code point: é is 2 bytes, € 3, the grinning face 4.
    press_key(e, key_of(#char "A"), SHORTCUT_MODIFIER);
    type_text(e, "e\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80z");
    expect_equal(field_text(), "e\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80z");
    press_key(e, .LEFT);
    press_key(e, .LEFT);
    press_key(e, .BACKSPACE);             // the €
    expect_equal(field_text(), "e\xC3\xA9\xF0\x9F\x98\x80z");
    press_key(e, .DELETE);                // the face
    expect_equal(field_text(), "e\xC3\xA9z");
    // Control characters and bytes that aren't UTF-8 aren't typed.
    type_text(e, "1\t2\n\xC0\x80\xED\xA0\x80\xF4\x90\x80\x80\xE2\x82");
    expect_equal(field_text(), "e\xC3\xA912z");
    // Plain keys are the field's while typing; Ctrl-S is the host's.
    expect(press_key(e, .F5), "F5 wasn't the field's");
    expect(!press_key(e, key_of(#char "S"), .CONTROL), "Ctrl-S was the field's");
    // Enter finishes.
    expect(press_key(e, .ENTER));
    expect(!editor_wants_keyboard(e), "Enter didn't finish");
    expect(test_results.count > 0 && test_results[test_results.count - 1] == .ENTERED, tprint("%", test_results));
} @test

escape_puts_the_text_back :: (t: *Test) {
    class := make_plugin_class(Text_Tester);
    host: Fake_Host;
    e, instance := make_text_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    set_text(*test_field, "keep");
    press(e, 50, 15);
    release(e, 50, 15);
    press_key(e, key_of(#char "A"), SHORTCUT_MODIFIER);
    type_text(e, "gone");
    expect_equal(field_text(), "gone");
    expect(press_key(e, .ESCAPE));
    expect_equal(field_text(), "keep");
    expect(test_results.count > 0 && test_results[test_results.count - 1] == .CANCELLED, tprint("%", test_results));
    // A click outside finishes, and the field hears DONE.
    press(e, 50, 15, time = 5000);
    release(e, 50, 15);
    type_text(e, "!");
    press(e, 180, 70, time = 9000);
    release(e, 180, 70);
    expect_equal(field_text(), "keep!");
    expect(test_results[test_results.count - 1] == .DONE, tprint("%", test_results));
    // The window losing the keyboard finishes too.
    press(e, 50, 15, time = 20000);
    release(e, 50, 15);
    ev := Ui_Event.{kind = .FOCUS_OUT};
    render(e, *ev);
    expect(!editor_wants_keyboard(e));
    expect(test_results[test_results.count - 1] == .DONE, tprint("%", test_results));
} @test

// Character i starts at x 14 + 8 i. A click nearest a boundary puts the cursor there; a drag selects; a double click
// selects all; Tab goes to the next field, all of it selected.
the_mouse_places_the_cursor_and_selects :: (t: *Test) {
    class := make_plugin_class(Text_Tester);
    host: Fake_Host;
    e, instance := make_text_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    set_text(*test_field, "abcdef");
    press(e, 33.0, 15);       // 14 + 2 * 8 + 3       // nearer 2 than 3
    release(e, 33.0, 15);
    expect_equal(e.ui.edit.cursor, 2);
    expect_equal(e.ui.edit.anchor, 2);
    press(e, 20.0, 15, time = 1000);     // 14 + 1 * 8 - 2
    move(e, 47.0, 15);                   // 14 + 4 * 8 + 1
    release(e, 47.0, 15);
    expect(e.ui.edit.anchor == 1 && e.ui.edit.cursor == 4, tprint("% %", e.ui.edit.anchor, e.ui.edit.cursor));
    type_text(e, "-");
    expect_equal(field_text(), "a-ef");
    press(e, 20, 15, time = 3000);
    release(e, 20, 15);
    press(e, 21, 15, time = 3200);
    release(e, 21, 15);
    expect(e.ui.edit.anchor == 0 && e.ui.edit.cursor == 4, tprint("% %", e.ui.edit.anchor, e.ui.edit.cursor));
    set_text(*test_field_2, "two");
    press_key(e, .TAB);
    expect(e.ui.edit.id == cast(u64) *test_field_2, "Tab didn't move to the second field");
    expect(e.ui.edit.anchor == 0 && e.ui.edit.cursor == 3, tprint("% %", e.ui.edit.anchor, e.ui.edit.cursor));
    type_text(e, "2");
    expect_equal(text_of(*test_field_2), "2");
    expect(test_results[test_results.count - 1] == .DONE, tprint("%", test_results));      // the first finished
} @test

// Copy, cut and paste through the editor's own clipboard (a window gives it to other programs: see gui_keys_x11.jai),
// and a paste longer than the field cut at a whole character.
the_clipboard_copies_cuts_and_pastes :: (t: *Test) {
    class := make_plugin_class(Text_Tester);
    host: Fake_Host;
    e, instance := make_text_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    set_text(*test_field, "copy me");
    press(e, 50, 15);
    release(e, 50, 15);
    press_key(e, .HOME);
    press_key(e, .RIGHT, .SHIFT);
    press_key(e, .RIGHT, .SHIFT);
    press_key(e, .RIGHT, .SHIFT);
    press_key(e, .RIGHT, .SHIFT);
    expect(press_key(e, key_of(#char "C"), SHORTCUT_MODIFIER));
    expect_equal(e.clipboard, "copy");
    press_key(e, .END);
    expect(press_key(e, key_of(#char "V"), SHORTCUT_MODIFIER));
    expect_equal(field_text(), "copy mecopy");
    press_key(e, key_of(#char "A"), SHORTCUT_MODIFIER);
    press_key(e, key_of(#char "X"), SHORTCUT_MODIFIER);
    expect_equal(field_text(), "");
    expect_equal(e.clipboard, "copy mecopy");
    // 85 three-byte characters are 255 bytes; one more byte of room, so the 86th doesn't fit and isn't cut in half.
    long: [..] u8;
    long.allocator = temp;
    for 1..100 array_add(*long, 0xE2, 0x82, 0xAC);
    set_clipboard(e, cast(string) long);
    press_key(e, key_of(#char "V"), SHORTCUT_MODIFIER);
    expect_equal(test_field.count, 255);
    expect_equal(field_text(), slice(cast(string) long, 0, 255));
} @test

utf16_for_windows :: (t: *Test) {
    units := utf8_to_utf16("a\xE2\x82\xAC\xF0\x9F\x98\x80");
    expect(units.count == 5 && units[0] == 0x61 && units[1] == 0x20AC && units[2] == 0xD83D && units[3] == 0xDE00 && units[4] == 0, tprint("%", units));
    back := utf16_to_utf8(units);
    expect_equal(back, "a\xE2\x82\xAC\xF0\x9F\x98\x80");
    lone := u16.[0x62, 0xD800, 0x63];
    expect_equal(utf16_to_utf8(lone), "bc");
} @test

text_fields_render_the_golden_image :: (t: *Test) {
    class := make_plugin_class(Text_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    test_field = .{};
    set_text(*test_field, "Some text, long enough to scroll the field along");
    set_text(*test_field_2, "Idle field");
    press(e, 50, 15);
    release(e, 50, 15);
    press_key(e, .END);
    press_key(e, .LEFT, .SHIFT);
    press_key(e, .LEFT, .SHIFT);
    press_key(e, .LEFT, .SHIFT);
    expect_golden(e.canvas, "text_fields");
} @test

// --- Typed values

// Ctrl-click (Command-click) on Gain's knob opens the box with "-6.00 dB", all selected; what's typed is read as the
// parameter's own text when Enter is pressed, as one gesture.
a_value_is_typed :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    press_with(e, KNOB_X, KNOB_Y, SHORTCUT_MODIFIER);
    release(e, KNOB_X, KNOB_Y);
    expect_equal(e.ui.value_entry.index, 0);
    expect_equal(text_of(*e.ui.value_entry.field), "-6.00 dB");
    expect(e.ui.edit.anchor == 0 && e.ui.edit.cursor == 8, tprint("% %", e.ui.edit.anchor, e.ui.edit.cursor));
    expect_equal(host.log.count, 0);
    expect_golden(e.canvas, "value_entry");
    type_text(e, "3.5");
    expect(press_key(e, .ENTER));
    expect_equal(host.values[0], 3.5);
    expect(host.log.count == 3 && host.log[0] == "begin 0" && host.log[1] == "perform 0 3.5" && host.log[2] == "end 0", tprint("%", host.log));
    expect_equal(e.ui.value_entry.index, -1);
    // Text it can't read leaves the box open, all selected; Escape closes it with no change.
    press_with(e, KNOB_X, KNOB_Y, SHORTCUT_MODIFIER, time = 5000);
    release(e, KNOB_X, KNOB_Y);
    type_text(e, "loud");
    press_key(e, .ENTER);
    expect_equal(e.ui.value_entry.index, 0);
    expect(e.ui.edit.id == VALUE_ENTRY_ID && e.ui.edit.anchor == 0 && e.ui.edit.cursor == 4, tprint("% % %", e.ui.edit.id, e.ui.edit.anchor, e.ui.edit.cursor));
    press_key(e, .ESCAPE);
    expect_equal(e.ui.value_entry.index, -1);
    expect_equal(host.values[0], 3.5);
    // A double click on the value under the knob (y 56 + 56 + 4) opens it too; a unit-less number, and "-inf" for the
    // bottom of the range, are read; a click elsewhere applies what's there.
    press(e, KNOB_X, 120, time = 10000);
    release(e, KNOB_X, 120);
    press(e, KNOB_X, 120, time = 10200);
    release(e, KNOB_X, 120);
    expect_equal(e.ui.value_entry.index, 0);
    type_text(e, "-inf");
    press(e, 300, 20, time = 20000);
    release(e, 300, 20);
    expect_equal(host.values[0], -60.0);
    expect_equal(e.ui.value_entry.index, -1);
    // Shape is an enum: its names (title case, as hosts show them) are read. Enter on a knob reached by Tab opens the box too.
    press_key(e, .TAB);
    press_key(e, .TAB);
    press_key(e, .TAB);
    expect_equal(focus_of(e), 2);
    press_key(e, .ENTER);
    expect_equal(e.ui.value_entry.index, 2);
    type_text(e, "Soft");
    press_key(e, .ENTER);
    expect_equal(host.values[2], 0.0);
    expect_equal(focus_of(e), 2);       // back on the knob, for the next Tab
    // A read-only parameter has no box.
    press_with(e, 160, 192, SHORTCUT_MODIFIER, time = 30000);
    release(e, 160, 192);
    expect_equal(e.ui.value_entry.index, -1);
} @test

// --- Tooltips

fake_now: s64;
fake_clock :: () -> s64 { return fake_now; }

// After 600 ms at rest on a control, its name and value; a press hides it; leaving the editor, or turning them off,
// too.
a_tooltip_shows_after_a_rest :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    e.clock = fake_clock;
    fake_now = 1000;
    move(e, KNOB_X, KNOB_Y);
    expect(!e.ui.tips.shown && e.dirty, "no pass asked for while a tooltip waits");
    fake_now = 1599;
    render(e);
    expect(!e.ui.tips.shown, "a tooltip showed too soon");
    fake_now = 1600;
    render(e);
    expect(e.ui.tips.shown, "no tooltip after 600 ms");
    expect_equal(cast(string) array_view(e.ui.tips.text, 0, e.ui.tips.count), "Gain: -6.00 dB");
    expect_golden(e.canvas, "tooltip");
    // A move within the control keeps it; to another control starts again.
    move(e, KNOB_X + 2, KNOB_Y);
    expect(e.ui.tips.shown);
    move(e, 160, KNOB_Y);
    expect(!e.ui.tips.shown);
    fake_now = 2300;
    render(e);
    expect_equal(cast(string) array_view(e.ui.tips.text, 0, e.ui.tips.count), "Mix: 0.50");
    expect(e.ui.tips.shown);
    // A press hides it until the pointer leaves the control.
    press(e, 160, KNOB_Y, time = 100000);
    release(e, 160, KNOB_Y);
    fake_now = 5000;
    render(e);
    expect(!e.ui.tips.shown, "a tooltip came back after a press");
    // The wheel hides it too.
    move(e, KNOB_X, KNOB_Y);
    fake_now = 6000;
    render(e);
    expect(e.ui.tips.shown);
    wheel(e, KNOB_X, KNOB_Y, 1);
    fake_now = 7000;
    render(e);
    expect(!e.ui.tips.shown, "a tooltip came back after the wheel");
    // Leaving the editor: none.
    move(e, 160, KNOB_Y);
    fake_now = 7100;
    render(e);
    move(e, KNOB_X, KNOB_Y);
    fake_now = 8000;
    render(e);
    expect(e.ui.tips.shown);
    ev := Ui_Event.{kind = .LEAVE, x = KNOB_X, y = KNOB_Y};     // where X last saw the pointer, say: the editor forgets it
    render(e, *ev);
    expect(!e.ui.tips.shown);
    // Turned off.
    e.ui.tooltips = false;
    move(e, KNOB_X, KNOB_Y);
    fake_now = 20000;
    render(e);
    expect(!e.ui.tips.shown);
} @test

Tip_Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.gui-tips", name = "Tips", vendor = "jai-libs"};
    level: float = 0.5;       @Param(min=0,max=1)
    EDITOR_SIZE :: int.[200, 80];
    editor :: (t: *Tip_Tester, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        fill_rect_l(ui, 150, 50, 40, 20, ui.theme.accent);
        tooltip(ui, 150, 50, 40, 20, "A button of its own");
    }
    process :: (t: *Tip_Tester, b: *Process_Block) {}
}

// A control of the plugin's own, near the bottom right: the box goes above the pointer and stays inside the editor.
a_control_of_its_own_has_a_tooltip :: (t: *Test) {
    class := make_plugin_class(Tip_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    e.clock = fake_clock;
    fake_now = 0;
    move(e, 185, 65);
    fake_now = 700;
    render(e);
    expect(e.ui.tips.shown);
    expect_equal(cast(string) array_view(e.ui.tips.text, 0, e.ui.tips.count), "A button of its own");
    expect_golden(e.canvas, "tooltip_own");
    // Nothing here takes the keyboard, so Tab is the host's.
    expect(!press_key(e, .TAB), "Tab was used with nothing to move to");
} @test
