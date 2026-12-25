// What the Jai side adds to Dear ImGui: scopes that close themselves, strings without a 0 or a limit, typed numbers and enums, text fields that grow, and what happens at the edges.
// What's drawn is compared with C++ in draw_data.jai.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "dear-imgui";

// ---- Scopes -------------------------------------------------------------------------------------------------------------------------------------------

mistakes: [..] string;
note_mistake :: (message: string) { array_add(*mistakes, copy_string(message)); }
forget_mistakes :: () {
    for mistakes free(it);
    array_reset(*mistakes);
}

leave_early :: (how: int) -> int {
    for 1..3 {
        window("Early", #code {
            tree_node("Tree", #code {
                with_id(5, #code {
                    if how == 0 return it;
                    if how == 1 break;
                    if how == 2 continue;
                });
            }, .DEFAULT_OPEN);
        });
    }
    return 100;
}

scopes_close_on_every_way_out :: (t: *Test) {
    defer forget_mistakes();
    ui := create_imgui(.{ mistake_handler = note_mistake });
    defer close(*ui);
    for how: 0..2 {
        for 1..3 {      // a window is hidden in its first frame
            begin_frame(*ui, 400, 400);
            result := leave_early(how);
            expect_equal(result, ifx how == 0 then 1 else 100);
            finish_test_frame(*ui);
        }
    }
    expect_equal(mistakes.count, 0);
} @test

// The same rule for each pair: if begin says false, there's nothing to end. For windows and child areas, that isn't Dear ImGui's own.
begin_that_says_false_needs_no_end :: (t: *Test) {
    defer forget_mistakes();
    ui := create_imgui(.{ mistake_handler = note_mistake });
    defer close(*ui);
    closed := false;
    shown, collapsed, children := 0, 0, 0;
    for 1..4 {
        begin_frame(*ui, 400, 400);
        if begin_window("Closed", *closed) { defer end_window(); shown += 1; }
        set_next_window_collapsed(true);
        if begin_window("Collapsed") { defer end_window(); collapsed += 1; }
        if begin_window("Open") {
            defer end_window();
            empty_space(.{ 10, 2000 });
            if begin_child("far below", .{ 100, 100 }) { defer end_child(); children += 1; }
            if begin_popup("nothing") { defer end_popup(); shown += 1; }
            if begin_table("table", 2) { defer end_table(); }
        }
        finish_test_frame(*ui);
    }
    expect_equal(shown, 0);
    assert_that(collapsed, less_than(4));
    expect_equal(mistakes.count, 0);
} @test

// What set_next_window_* said is for the window that isn't shown, and not for the one after it.
a_closed_window_takes_its_settings_along :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    closed := false;
    position: Vector2;
    for 1..2 {
        begin_frame(*ui, 400, 400);
        set_next_window_position(.{ 300, 300 });
        window("Closed", #code {}, *closed);
        window("Other", #code { position = window_position(); });
        finish_test_frame(*ui);
    }
    assert_that(position.x, less_than(200));
} @test

a_missing_end_is_reported_and_repaired :: (t: *Test) {
    defer forget_mistakes();
    ui := create_imgui(.{ mistake_handler = note_mistake });
    defer close(*ui);
    for 1..2 {
        begin_frame(*ui, 400, 400);
        begin_window("Left open");
        push_id(7);
        finish_test_frame(*ui);
    }
    expect(mistakes.count >= 2);
    said_window, said_id := false, false;
    for mistakes {
        if contains(it, "Missing End()") && contains(it, "Left open") said_window = true;
        if contains(it, "Missing PopID()") && contains(it, "Left open") said_id = true;
    }
    expect(said_window);
    expect(said_id);

    // The interface still works.
    forget_mistakes();
    run_frames(*ui, 2, #code { text("fine"); });
    expect_equal(mistakes.count, 0);
} @test

// ---- Text ---------------------------------------------------------------------------------------------------------------------------------------------

text_is_shown_as_print_would_and_as_it_is_without_arguments :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    run_frames(*ui, 2, #code {
        text("% of %", 3, "seven");
        a, b := item_rect();
        expect_equal(b.x - a.x, text_size("3 of seven").x);
        text("100% %s %n");                        // would crash as a C format
        a, b = item_rect();
        expect_equal(b.x - a.x, text_size("100% %s %n").x);
        bullet_text("%n %s");
        label_text("%s", "%n%n");
        text_wrapped("%s");
        tooltip("%s");
        text("");
    });
} @test

// Labels and texts have no 0 at the end here, and may be of any length.
strings_need_no_zero_and_have_no_limit :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    whole := "ButtonAndMore";
    part := slice(whole, 0, 6);
    long: [100_000] u8;
    for * long it.* = #char "x";
    long_text := cast(string) long;
    run_frames(*ui, 2, #code {
        button(part);
        a, b := item_rect();
        expect_equal(b.x - a.x, text_size("Button").x + 8);    // the style's padding is 4 on each side
        expect_equal(text_size(long_text).x, 100_000 * text_size("x").x);
        button(long_text);
        a, b = item_rect();
        expect_equal(b.x - a.x, 100_000 * text_size("x").x + 8);
    });
} @test

// Calls give back the temporary storage that they used, so a program that never resets it doesn't grow.
widgets_leave_no_temporary_storage_behind :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    value: float;
    vector: Vector3;
    index := 0;
    shape := Priority.HIGH;
    typed: string;
    run_frames(*ui, 3, #code {
        before := context.temporary_storage.total_bytes_occupied;
        text("% %", 1, "a longer text than fits into nothing");
        button("Button"); slider("Slider", *value, 0, 1, "% dB"); drag("Drag", *vector); input_number("Number", *value);
        combo("Combo", *index, string.["a", "b"]); combo("Enum", *shape); list_box("List", *index, string.["a", "b"]);
        input_text("Text", *typed, "hint"); input_text_lines("Lines", *typed); tooltip("tip %", 1); label_text("a", "%", 2); bullet_text("%", 3);
        table("table", 2, #code { table_column("One"); table_headers(); });
        expect_equal(context.temporary_storage.total_bytes_occupied, before);
    });
} @test

// Also while text is typed, and the text grows: into a string, into an array, and into an array in temporary storage, which keeps what it needs there.
text_fields_leave_no_temporary_storage_behind :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    typed: string;
    defer free(typed);
    array: [..] u8;
    defer array_free(array);
    in_temp: [..] u8;
    in_temp.allocator = temp;
    left := 0;
    long := "a text that is long enough to make each of them grow more than once";
    for field: 0..2 {
        run_frames(*ui, 6, #code {
            if frame == 1 set_keyboard_focus_here();
            before := context.temporary_storage.total_bytes_occupied;
            if field == {
                case 0; input_text("String", *typed, "hint");
                case 1; input_text("Array", *array, "hint");
                case 2; input_text_lines("In temporary storage", *in_temp);
            }
            if field < 2 && context.temporary_storage.total_bytes_occupied != before left += 1;
            if frame == 3 add_text(*ui, long);
        });
    }
    expect_equal(left, 0);
    expect_equal(typed, long);
    expect_equal(cast(string) array, long);
    expect_equal(cast(string) in_temp, long);
} @test

// ---- Numbers and choices ------------------------------------------------------------------------------------------------------------------------------

Priority :: enum u8 { LOW :: 10; NORMAL :: 20; HIGH :: 30; }
Style :: enum_flags u16 { BOLD; ITALIC; UNDERLINED; FANCY :: BOLD | ITALIC; }

// Each size of number is written with its own width: the bytes around it stay as they are.
sliders_write_numbers_of_every_size :: (t: *Test) {
    check :: ($T: Type) {
        ui := create_imgui();
        defer close(*ui);
        numbers := T.[ 77, 0, 77 ];
        place: Rect;
        run_frames(*ui, 3, #code {
            slider("Slider", *numbers[1], 0, 100);
            place = last_rect();
        });
        add_mouse_position(*ui, place.low.x + (65 * 400 / 100) - 10, middle_of(place).y);
        add_mouse_button(*ui, .LEFT, true);
        run_frames(*ui, 3, #code { slider("Slider", *numbers[1], 0, 100); });
        add_mouse_button(*ui, .LEFT, false);
        run_frames(*ui, 2, #code { slider("Slider", *numbers[1], 0, 100); });
        assert_that(cast(float64) numbers[1], greater_than(50.0));
        assert_that(cast(float64) numbers[1], at_most(100.0));
        expect(numbers[0] == 77 && numbers[2] == 77, tprint("% beside it: %", T, numbers));
    }
    check(s8);  check(u8);  check(s16); check(u16); check(s32); check(u32); check(s64); check(u64); check(float32); check(float64); check(int);
} @test

// Types a number into a field that starts with `start`, and returns the field's value and how it looked.
type_number :: ($T: Type, start: T, typed: string, format := "", decimals := -1) -> T, string {
    ui := create_imgui();
    defer close(*ui);
    clip: string;
    set_clipboard(*ui, *clip, (c: *string) -> string { return c.*; }, (c: *string, s: string) { free(c.*); c.* = copy_string(s); });
    value := start;
    run_frames(*ui, 12, #code {
        if frame == 1 set_keyboard_focus_here();
        input_number("Number", *value, format = format, decimals = decimals);
        // Ctrl+A, Ctrl+C: what the field shows is copied to the clipboard.
        if frame == 3 { add_modifiers(*ui, .CTRL); press_key(*ui, .A); }
        if frame == 4 press_key(*ui, .C);
        if frame == 6 add_modifiers(*ui, 0);
        if frame == 7 add_text(*ui, typed);
        if frame == 9 press_key(*ui, .ENTER);
    });
    return value, clip;
}

numbers_are_shown_and_typed_exactly :: (t: *Test) {
    a, a_shown := type_number(s64, -9_007_199_254_740_993, "9223372036854775807");
    defer free(a_shown);
    expect_equal(a_shown, "-9007199254740993");
    expect_equal(a, 9223372036854775807);
    b, b_shown := type_number(u64, 18446744073709551615, "12345678901234567890");
    defer free(b_shown);
    expect_equal(b_shown, "18446744073709551615");
    expect_equal(b, cast(u64) 12345678901234567890);
    c, c_shown := type_number(float64, 0.125, "0.1", decimals = 6);
    defer free(c_shown);
    expect_equal(c_shown, "0.125000");
    expect_equal(c, cast(float64) 0.1);
    d, d_shown := type_number(u8, 250, "7");
    defer free(d_shown);
    expect_equal(d_shown, "250");
    expect_equal(d, 7);
    e, e_shown := type_number(float32, 1.5, "2.25");
    defer free(e_shown);
    expect_equal(e_shown, "1.500");
    expect_equal(e, 2.25);
} @test

// Text around the number is part of what's shown, with percent signs as they are.
formats_are_literal_but_for_the_first_percent :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    half: float = 0.5;
    whole: s64 = 42;
    run_frames(*ui, 2, #code {
        slider("a", *half, 0, 1, "% % %d", decimals = 1);
        slider("b", *whole, 0, 100, "n% is %s");
    });
    // "0.5 % %d" must be shown. Counts the letters that are drawn.
    letters :: (ui: *Imgui, body: Code) -> int #expand {
        drawn: Imgui_Frame;
        for 1..2 {
            begin_frame(ui, 400, 400);
            set_next_window_position(.{});
            set_next_window_size(.{ 400, 400 });
            window("Letters", #code { #insert body; }, flags = .NO_DECORATION);
            drawn = finish_test_frame(ui);
        }
        corners := 0;
        for draw_commands(drawn) corners += it.indices.count;
        return corners / 6;
    }
    formatted := letters(*ui, #code { slider("##a", *half, 0, 1, "% % %d", decimals = 1); });
    plain     := letters(*ui, #code { slider("##a", *half, 0, 1, " ", decimals = 1); });
    expect_equal(formatted - plain, "0.5%%d".count);    // spaces aren't drawn
} @test

checkbox_changes_one_flag :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    style := Style.UNDERLINED;
    bold, fancy: Rect;
    draw :: () #expand {
        run_frames(*ui, 3, #code {
            checkbox("Bold", *style, .BOLD);
            bold = last_rect();
            checkbox("Fancy", *style, .FANCY);
            fancy = last_rect();
        });
    }
    click :: (r: Rect) #expand { move_to(*ui, r); draw(); add_mouse_button(*ui, .LEFT, true); draw(); add_mouse_button(*ui, .LEFT, false); draw(); }
    draw();
    click(bold);
    expect_equal(style, Style.UNDERLINED | .BOLD);
    click(fancy);       // half set, so it's completed
    expect_equal(style, Style.UNDERLINED | .BOLD | .ITALIC);
    click(fancy);
    expect_equal(style, Style.UNDERLINED);
} @test

combo_chooses_enum_values_that_arent_indices :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    priority := Priority.NORMAL;
    changes := 0;
    place: Rect;
    draw :: (frames: int) #expand {
        run_frames(*ui, frames, #code {
            if combo("Priority", *priority) changes += 1;
            place = last_rect();
        });
    }
    draw(2);
    move_to(*ui, place);
    add_mouse_button(*ui, .LEFT, true);
    draw(2);
    add_mouse_button(*ui, .LEFT, false);
    draw(3);
    press_key(*ui, .DOWN_ARROW);
    draw(4);
    press_key(*ui, .ENTER);
    draw(4);
    expect_equal(priority, Priority.HIGH);
    expect_equal(changes, 1);
} @test

an_index_out_of_range_shows_nothing :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    a, b: s32 = -1;
    b = 99;
    strange := cast(Priority) 3;
    run_frames(*ui, 2, #code {
        combo("a", *a, string.["x", "y"]);
        combo("b", *b, string.["x", "y"]);
        combo("c", *strange);
        list_box("d", *b, string.[]);
        combo("e", *a, string.[]);
    });
    expect(a == -1 && b == 99 && cast(int) strange == 3);
} @test

// ---- Text fields --------------------------------------------------------------------------------------------------------------------------------------

// Types `typed` at the end of a field, in one go.
type_into :: (value: *$T, typed: string, flags: Imgui_Input_Text_Flags = 0) -> changes: int {
    ui := create_imgui();
    defer close(*ui);
    changes := 0;
    run_frames(*ui, 10, #code {
        if frame == 1 set_keyboard_focus_here();
        if input_text("Field", value, flags = flags) changes += 1;
        if frame == 3 press_key(*ui, .END);
        if frame == 5 add_text(*ui, typed);
    });
    return changes;
}

text_fields_grow_without_a_limit :: (t: *Test) {
    long := NewArray(50_000, u8);
    defer array_free(long);
    for * long it.* = cast(u8) (#char "a" + it_index % 26);
    typed := cast(string) long;

    text_value := copy_string("start ");
    expect_equal(type_into(*text_value, typed), 1);
    expect_equal(text_value, tprint("start %", typed));
    free(text_value);

    empty: string;
    expect_equal(type_into(*empty, "é€😀"), 1);
    expect_equal(empty, "é€😀");
    free(empty);

    array: [..] u8;
    array_add(*array, ..cast([] u8) "start ");
    expect_equal(type_into(*array, typed), 1);
    expect_equal(cast(string) array, tprint("start %", typed));
    array_free(array);
} @test

// An unchanged text isn't touched, so it may be a literal as long as nobody types. Read-only fields can always have one.
an_unchanged_text_stays_where_it_is :: (t: *Test) {
    literal := "can't be freed";
    before := literal.data;
    expect_equal(type_into(*literal, "x", flags = .READ_ONLY), 0);
    expect_equal(literal.data, before);
    expect_equal(type_into(*literal, ""), 0);
    expect_equal(literal.data, before);

    // Typing the same text over it changes nothing either.
    ui := create_imgui();
    defer close(*ui);
    run_frames(*ui, 10, #code {
        if frame == 1 set_keyboard_focus_here();        // which selects all
        input_text("Field", *literal);
        if frame == 4 add_text(*ui, "can't be freed");
    });
    expect_equal(literal.data, before);
} @test

// The old text is freed and the new one allocated with context.allocator, and nothing else.
text_fields_neither_leak_nor_free_twice :: (t: *Test) {
    Counter :: struct { live: int; total: int; }
    counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
        counter := cast(*Counter) data;
        if mode == .ALLOCATE { counter.live += 1; counter.total += 1; }
        if mode == .FREE && old_memory counter.live -= 1;
        default := context.default_allocator;
        return default.proc(mode, size, old_size, old_memory, default.data);
    }
    ui := create_imgui();
    defer close(*ui);
    counter: Counter;
    value: string;
    run_frames(*ui, 20, #code {
        if frame == 1 set_keyboard_focus_here();
        if frame > 2 && frame < 12 add_text(*ui, "ab");
        push_allocator(.{ counting, *counter });
        input_text("Field", *value);
    });
    expect_equal(value, "ababababababababab");
    expect_equal(counter.live, 1);
    assert_that(counter.total, at_least(5));
    { push_allocator(.{ counting, *counter }); free(value); }
    expect_equal(counter.live, 0);
} @test

// With Enter as the only signal, the text is still written while typing.
enter_returns_true :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    value: string;
    defer free(value);
    entered := 0;
    run_frames(*ui, 14, #code {
        if frame == 1 set_keyboard_focus_here();
        if input_text("Field", *value, flags = .ENTER_RETURNS_TRUE) entered += 1;
        if frame == 4 add_text(*ui, "done");
        if frame == 8 { expect_equal(entered, 0); press_key(*ui, .ENTER); }
    });
    expect_equal(entered, 1);
    expect_equal(value, "done");
} @test

lines_can_be_typed :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    value: string;
    defer free(value);
    run_frames(*ui, 14, #code {
        if frame == 1 set_keyboard_focus_here();
        input_text_lines("Field", *value);
        if frame == 4 add_text(*ui, "one");
        if frame == 6 press_key(*ui, .ENTER);
        if frame == 8 add_text(*ui, "two");
    });
    expect_equal(value, "one\ntwo");
} @test

// ---- Everything else ----------------------------------------------------------------------------------------------------------------------------------

long_lists_make_only_the_rows_that_show :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    made, first, last, broke := 0, 0, 0, 0;
    run_frames(*ui, 4, #code {
        top := cursor_position().y;
        for visible_rows(50) { text("one"); broke += 1; break; }
        after := cursor_position().y;
        expect_equal(after, top + line_height() + 4);               // the style's spacing
        for visible_rows(50, height = 20) { text("one"); break; }
        expect_equal(cursor_position().y, after + 50 * 20);
        set_cursor_position(window_position() + .{ 8, 30 });
        made = 0;
        for visible_rows(1_000_000) { text("Row %", it); made += 1; if made == 1 first = it; last = it; }
        _, largest := window_scroll();
        if frame == 3 assert_that(largest.y, greater_than(1_000_000 * 10.0));
    });
    expect_equal(first, 0);
    assert_that(made, less_than(60));
    assert_that(made, greater_than(10));
    assert_that(last, less_than(1_000_000));
    expect_equal(broke, 4);
} @test

tables_tell_how_they_are_sorted :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    sorts: [..] Imgui_Table_Sort;
    sorts.allocator = temp;
    header: Rect;
    draw :: (frames: int) #expand {
        run_frames(*ui, frames, #code {
            table("table", 2, #code {
                table_column("Name", .DEFAULT_SORT);
                table_column("Size", id = 42);
                table_headers();
                header = last_rect();
                sort := table_sort();
                if sort.changed array_add(*sorts, sort);
                table_next_column(); text("a");
            }, .SORTABLE);
        });
    }
    draw(3);
    expect_equal(sorts.count, 1);
    expect(sorts[0].column == 0 && sorts[0].direction == .ASCENDING);
    move_to(*ui, header);
    draw(1);
    add_mouse_button(*ui, .LEFT, true);
    draw(1);
    add_mouse_button(*ui, .LEFT, false);
    draw(3);
    expect_equal(sorts.count, 2);
    expect(sorts[1].column == 1 && sorts[1].id == 42);
} @test

values_can_be_dragged_and_dropped :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    Item :: struct { number: int; name: string; }
    got: Item;
    drops := 0;
    from, to: Rect;
    draw :: (frames: int) #expand {
        run_frames(*ui, frames, #code {
            button("From");
            from = last_rect();
            drag_source("item", Item.{ 7, "seven" }, "Item 7");
            button("To");
            to = last_rect();
            if drop_target("item", *got) drops += 1;
        });
    }
    draw(2);
    move_to(*ui, from); draw(1);
    add_mouse_button(*ui, .LEFT, true); draw(1);
    move_to(*ui, to); draw(3);
    expect_equal(drops, 0);
    add_mouse_button(*ui, .LEFT, false); draw(3);
    expect_equal(drops, 1);
    expect(got.number == 7 && got.name == "seven");
} @test

shortcuts_and_keys :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    saves, presses := 0, 0;
    saved_at := -1;
    run_frames(*ui, 10, #code {
        if shortcut(.CTRL, .S) { saves += 1; saved_at = frame; }
        if is_key_pressed(.S, repeat = false) presses += 1;
        if frame == 2 press_key(*ui, .S);
        if frame == 5 { add_modifiers(*ui, .CTRL); press_key(*ui, .S); }
        if frame == 7 add_modifiers(*ui, 0);
    });
    expect_equal(presses, 2);
    expect_equal(saves, 1);
    assert_that(saved_at, greater_than(5));     // and not for the S alone
} @test

no_file_is_written_unless_asked_for :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    run_frames(*ui, 2, #code {});
    expect(ui.state.io.IniFilename == null);
    expect(ui.state.io.LogFilename == null);
} @test

settings_go_from_one_interface_to_another :: (t: *Test) {
    position: Vector2;
    show :: (ui: *Imgui) -> Vector2 {
        position: Vector2;
        for 1..2 {
            begin_frame(ui, 800, 600);
            window("Kept", #code { position = window_position(); });
            finish_test_frame(ui);
        }
        return position;
    }
    a := create_imgui();
    defer close(*a);
    begin_frame(*a, 800, 600);
    set_next_window_position(.{ 321, 123 });
    window("Kept", #code {});
    finish_test_frame(*a);
    saved := settings_text(*a);
    defer free(saved);
    expect(contains(saved, "[Window][Kept]"));
    expect(contains(saved, "Pos=321,123"));

    b := create_imgui();
    defer close(*b);
    load_settings(*b, saved);
    expect_equal(show(*b), Vector2.{ 321, 123 });
} @test

settings_file_is_written_and_read :: (t: *Test) {
    path := tprint("%/settings.ini", temp_dir(t));
    a := create_imgui(.{ settings_file = path });
    begin_frame(*a, 800, 600);
    set_next_window_position(.{ 222, 111 });
    window("Kept", #code {});
    finish_test_frame(*a);
    close(*a);

    b := create_imgui(.{ settings_file = path });
    defer close(*b);
    position: Vector2;
    begin_frame(*b, 800, 600);
    window("Kept", #code { position = window_position(); });
    finish_test_frame(*b);
    expect_equal(position, Vector2.{ 222, 111 });
} @test

closing_and_the_zero_value_are_safe :: (t: *Test) {
    never: Imgui;
    close(*never);
    expect(!in_frame(never));
    _, error := add_font(*never, "x");
    expect(error.count > 0);

    ui := create_imgui();
    begin_frame(*ui, 100, 100);
    begin_window("Open");
    end_window();
    close(*ui);         // in the middle of a frame
    close(*ui);
    expect(ui.raw == null);
    expect(C.GetCurrentContext() == null);
} @test

scale_makes_everything_larger :: (t: *Test) {
    size :: (scale: float) -> Vector2 {
        ui := create_imgui(.{ scale = scale });
        defer close(*ui);
        r: Rect;
        run_frames(*ui, 2, #code { button("Button"); r = last_rect(); });
        return r.high - r.low;
    }
    one := size(1);
    two := size(2);
    expect_equal(two.y, one.y * 2);
    expect_near(two.x, one.x * 2, 4);
} @test

options_arrive :: (t: *Test) {
    ui := create_imgui(.{ theme = .LIGHT, docking = true, keyboard_navigation = false, font_size = 20 });
    defer close(*ui);
    expect(ui.state.io.ConfigFlags == cast(s32) C.ConfigFlags_.DockingEnable);
    assert_that(get_style_color(*ui, .WINDOW_BG).x, greater_than(0.9));
    set_theme(*ui, .DARK);
    assert_that(get_style_color(*ui, .WINDOW_BG).x, less_than(0.3));
    set_style_color(*ui, .WINDOW_BG, .{ 1, 0, 0, 1 });
    expect_equal(get_style_color(*ui, .WINDOW_BG), Vector4.{ 1, 0, 0, 1 });
    enable_feature(*ui, .DOCKING_ENABLE, false);
    expect(ui.state.io.ConfigFlags == 0);
    run_frames(*ui, 2, #code { expect_equal(line_height(), 20.0); });
} @test

windows_can_be_docked :: (t: *Test) {
    ui := create_imgui(.{ docking = true });
    defer close(*ui);
    size: Vector2;
    docked := false;
    for 1..4 {
        begin_frame(*ui, 400, 300);
        dock := dock_space_everywhere();
        set_next_window_dock(dock, .ALWAYS);
        window("Docked", #code { docked = is_window_docked(); size = window_size(); });
        finish_test_frame(*ui);
    }
    expect(docked);
    expect_equal(size.x, 400.0);
} @test

colors_convert :: (t: *Test) {
    expect_equal(color_from_hex(0xFF8000), Vector4.{ 1, 128/255.0, 0, 1 });
    expect_equal(color_from_hex(0x0000FF, 0.5), Vector4.{ 0, 0, 1, 0.5 });
    expect_equal(color_from_hsv(0, 1, 1), Vector4.{ 1, 0, 0, 1 });
    expect_equal(color_from_hsv(1.0/3, 0, 0.5), Vector4.{ 0.5, 0.5, 0.5, 1 });
} @test

// `Ui :: #import "dear-imgui";` works for everything but `for visible_rows(...)`, also for the macros.
Ui :: #import "dear-imgui";
a_named_import_works_for_the_macros :: (t: *Test) {
    ui := Ui.create_imgui();
    defer Ui.close(*ui);
    runs := 0;
    for 1..2 {
        Ui.begin_frame(*ui, 100, 100);
        Ui.window("Named", #code { Ui.with_id("x", #code { Ui.text("%", 1); runs += 1; }); });
        finish_test_frame(*ui);
    }
    expect(runs > 0);
} @test

copied_text_goes_through_the_program_s_clipboard :: (t: *Test) {
    Clip :: struct { text: string; gets: int; sets: int; }
    ui := create_imgui();
    defer close(*ui);
    clip: Clip;
    defer free(clip.text);
    set_clipboard(*ui, *clip,
        (c: *Clip) -> string { c.gets += 1; return c.text; },
        (c: *Clip, s: string) { c.sets += 1; free(c.text); c.text = copy_string(s); });
    from := copy_string("cöpied");
    to: string;
    defer free(from);
    defer free(to);
    run_frames(*ui, 16, #code {
        if frame == 1 set_keyboard_focus_here();
        input_text("From", *from);
        if frame == 8 set_keyboard_focus_here();
        input_text("To", *to);
        if frame == 2 add_modifiers(*ui, .CTRL);
        if frame == 3 press_key(*ui, .A);
        if frame == 5 press_key(*ui, .X);
        if frame == 10 press_key(*ui, .V);
        if frame == 13 expect_equal(clipboard_text(), "cöpied");
    });
    expect_equal(from, "");
    expect_equal(to, "cöpied");
    expect_equal(clip.sets, 1);
    assert_that(clip.gets, at_least(2));
} @test

// ---- Heights, input and the renderer's side -----------------------------------------------------------------------------------------------------------

// The heights that C++'s ImGui::ListBox(label, &index, items, count, rows) has in the same window (tools/oracle/list_box.cpp), with rows > items too.
list_box_is_as_high_as_upstream_s :: (t: *Test) {
    Case :: struct { count: int; rows: int; height: float; }
    CASES :: Case.[ .{ 3, 5, 95 }, .{ 3, -1, 61 }, .{ 10, -1, 129 }, .{ 10, 4, 78 }, .{ 0, -1, 19 }, .{ 3, 0, 19 } ];
    ITEMS :: string.["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"];
    ui := create_imgui();
    defer close(*ui);
    heights: [CASES.count] float;
    default_height: float;
    for 1..2 {
        begin_frame(*ui, 400, 1000);
        set_next_window_position(.{});
        set_next_window_size(.{ 400, 1000 });     // tall enough for all
        window("w", #code {
            index := 0;
            for CASES with_id(it_index, #code {
                list_box("list", *index, array_view(ITEMS, 0, it.count), it.rows);
                r := last_rect();
                heights[it_index] = r.high.y - r.low.y;
            });
            list_box("default", *index, array_view(ITEMS, 0, 3));
            r := last_rect();
            default_height = r.high.y - r.low.y;
        });
        finish_test_frame(*ui);
    }
    for CASES expect_equal(heights[it_index], it.height, tprint("% items, % rows", it.count, it.rows));
    expect_equal(default_height, 61.0);     // as -1
} @test

// Each modifier arrives as itself.
modifiers_arrive :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    for held: Imgui_Modifiers.[.CTRL, .SHIFT, .ALT, .SUPER, .CTRL | .SUPER, 0] {
        add_modifiers(*ui, held);
        begin_frame(*ui, 100, 100);
        io := C.GetIO();
        got: Imgui_Modifiers;
        if io.KeyCtrl  got |= .CTRL;
        if io.KeyShift got |= .SHIFT;
        if io.KeyAlt   got |= .ALT;
        if io.KeySuper got |= .SUPER;
        finish_test_frame(*ui);
        expect_equal(got, held);
    }
} @test

// begin_frame's `seconds` is the time that passes, which double clicks and animations go by. Dear ImGui wants some to pass.
begin_frame_passes_the_time :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    SECONDS :: float64.[0.25, 0.5, 0];
    deltas: [SECONDS.count] float;
    times: [SECONDS.count] float64;
    for SECONDS {
        begin_frame(*ui, 100, 100, it);
        deltas[it_index] = C.GetIO().DeltaTime;
        times[it_index] = C.GetTime();
        finish_test_frame(*ui);
    }
    expect_equal(deltas[0], 0.25);
    expect_equal(deltas[1], 0.5);
    expect_equal(deltas[2], cast(float) 0.00001);
    expect_equal(times[0], 0.25);
    expect_equal(times[1], 0.75);
} @test

// A draw list of more vertices than 16-bit indices reach is split into commands whose indices count from an offset into the vertices. Each rectangle here has
// its own color and place, and must come out of draw_commands with them, in order.
more_vertices_than_16_bit_indices_reach :: (t: *Test) {
    RECTS :: 20_000;    // 4 vertices each
    color_of :: (n: int) -> Vector4 { return .{ (n & 0xFF) / 255.0, ((n >> 8) & 0xFF) / 255.0, 0, 1 }; }
    corner_of :: (n: int) -> Vector2 { return .{ cast(float) (n % 200) * 2, cast(float) (n / 200) * 2 }; }
    ui := create_imgui();
    defer close(*ui);
    begin_frame(*ui, 400, 400);
    list := foreground_draw_list();
    for 0..RECTS - 1 draw_rect_filled(list, corner_of(it), corner_of(it) + .{ 1, 1 }, color_of(it));
    draws := draw_commands(finish_test_frame(*ui));

    next, wrong, triangles := 0, 0, 0;
    for draw: draws {
        for index: draw.indices {
            vertex := draw.vertices[index];
            n := cast(int) (vertex.color & 0xFFFF);
            if it_index % 6 == 0 { if n != next wrong += 1; next = n + 1; triangles += 2; }
            corner := corner_of(n);
            if (vertex.position.x != corner.x && vertex.position.x != corner.x + 1) || (vertex.position.y != corner.y && vertex.position.y != corner.y + 1) wrong += 1;
        }
    }
    assert_that(draws.count, at_least(2));
    expect_equal(triangles, RECTS * 2);
    expect_equal(next, RECTS);
    expect_equal(wrong, 0);
} @test

// A texture that Dear ImGui wants destroyed is only passed on once no frame uses it anymore, as upstream's renderers do (UnusedFrames > 0). Dear ImGui itself counts
// the first unused frame when it asks, so the state is made by hand here.
textures_in_use_are_not_destroyed :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    begin_frame(*ui, 100, 100);
    drawn := finish_test_frame(*ui);
    texture := drawn.raw.Textures.Data[0];
    // How many requests there are, and how many of them are to destroy.
    count :: (drawn: Imgui_Frame) -> all: int, destroy: int {
        requests := texture_requests(drawn);
        destroy := 0;
        for requests if it.kind == .DESTROY destroy += 1;
        return requests.count, destroy;
    }
    texture.Status = .WantDestroy;
    texture.UnusedFrames = 0;
    all, destroy := count(drawn);
    expect(all == 0 && destroy == 0, "used in this frame");
    texture.UnusedFrames = 1;
    all, destroy = count(drawn);
    expect(all == 1 && destroy == 1, "unused for a frame");
    texture.Status = .OK;
} @test
