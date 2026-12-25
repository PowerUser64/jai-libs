// The same interface, clicked and typed into in the same way, here and in C++ on Dear ImGui itself (tools/oracle/oracle.cpp). What's to be drawn must be the same, vertex by vertex, in each of 60 frames, and so must
// the values that the user changed. A wrapper that passes a wrong flag, default, format or type draws something else.
//
// tests/golden/draw_data.golden has a hash of each frame, and all of the last one. The hashes must be equal on linux-x64, on any processor: the archive is built without upstream's RSQRTSS,
// whose last bits differ between Intel and AMD (see IMGUI_DISABLE_SSE in vendor/include/imconfig.h). They also depend on the C library's sincosf and acosf, for circles, arcs and rounded corners, and glibc's
// results are the correctly rounded ones for all 2,546 calls here (checked on glibc 2.39, and the golden file came out the same with 2.43). Other C libraries and ARM64's glibc are untested, so elsewhere the hashes are only counted, and the last
// frame is compared with a little room. CI's `oracle` job writes the file again with C++ on its runner, and it must come out the same.
#import "Basic";
#import "Math";
#import "File";
#import "Extensions/Testing";
#import "dear-imgui";
#import "testkit";

#scope_file

Place :: struct { low, high: Vector2; }
Where :: enum { BUTTON; CHECKBOX; SLIDER; DRAG; COMBO; FIELD; TREE; LIST; TAB; }
Shape :: enum { SINE; SAW; SQUARE; NOISE; }
Flags :: enum_flags u32 { A; B; BOTH :: A | B; }

FRAMES :: 60;

hash_bytes :: (start: u64, data: *void, count: int) -> u64 {
    h := start;
    p := cast(*u8) data;
    for 0..count - 1 h = (h ^ p[it]) * 0x100_0000_01b3;
    return h;
}

take :: (bytes: *string, $T: Type) -> T {
    assert(bytes.count >= size_of(T), "the golden file is too short");
    value: T;
    memcpy(*value, bytes.data, size_of(T));
    bytes.data += size_of(T);
    bytes.count -= size_of(T);
    return value;
}

#scope_export
same_interface_as_in_cpp :: (t: *Test) {
    golden, ok := read_entire_file(tprint("%golden/draw_data.golden", #filepath));
    assert(ok, "no golden/draw_data.golden");
    rest := golden;
    defer free(golden);
    expect_equal(take(*rest, s64), FRAMES);

    ui := create_imgui();
    defer close(*ui);

    gain: float = 0.25;
    count: s32 = 3;
    muted := false;
    shape := Shape.SAW;
    color := Vector4.{ 0.2, 0.4, 0.8, 1 };
    triple := Vector3.{ 1, 2, 3 };
    precise: float64 = 0.5;
    small: u8 = 200;
    picked := 2;
    clicks := 0;
    flags := Flags.A;
    name := copy_string("Ada");
    defer free(name);
    wave: [40] float;
    for * wave it.* = cast(float) ((it_index * 7) % 11) / 11.0;
    places: [#run enum_highest_value(Where) + 1] Place;

    middle :: (p: Place) -> Vector2 { return .{ (p.low.x + p.high.x) * 0.5, (p.low.y + p.high.y) * 0.5 }; }
    move :: (where: Where) #expand { at := middle(places[where]); add_mouse_position(*ui, at.x, at.y); }
    place :: (where: Where) #expand { places[where].low, places[where].high = item_rect(); }

    same_hashes := 0;
    for frame: 0..FRAMES - 1 {
        reset_temporary_storage();
        if frame == {
            case 3;  move(.BUTTON);
            case 4;  add_mouse_button(*ui, .LEFT, true);
            case 5;  add_mouse_button(*ui, .LEFT, false);
            case 7;  move(.CHECKBOX); add_mouse_button(*ui, .LEFT, true);
            case 9;  add_mouse_button(*ui, .LEFT, false);
            case 11; add_mouse_position(*ui, places[Where.SLIDER].low.x + 100, middle(places[Where.SLIDER]).y); add_mouse_button(*ui, .LEFT, true);
            case 13; add_mouse_position(*ui, places[Where.SLIDER].low.x + 150, middle(places[Where.SLIDER]).y);
            case 14; add_mouse_button(*ui, .LEFT, false);
            case 16; move(.DRAG); add_mouse_button(*ui, .LEFT, true);
            case 18; add_mouse_position(*ui, middle(places[Where.DRAG]).x + 40, middle(places[Where.DRAG]).y);
            case 20; add_mouse_button(*ui, .LEFT, false);
            case 22; move(.COMBO); add_mouse_button(*ui, .LEFT, true);
            case 23; add_mouse_button(*ui, .LEFT, false);
            case 26; add_key(*ui, .DOWN_ARROW, true);
            case 27; add_key(*ui, .DOWN_ARROW, false);
            case 28; add_key(*ui, .ENTER, true);
            case 29; add_key(*ui, .ENTER, false);
            case 32; move(.FIELD); add_mouse_button(*ui, .LEFT, true);
            case 33; add_mouse_button(*ui, .LEFT, false);
            case 35; add_key(*ui, .END, true); add_key(*ui, .END, false);
            case 37; add_text(*ui, " Lövelace 100%");
            case 40; add_key(*ui, .BACKSPACE, true); add_key(*ui, .BACKSPACE, false);
            case 42; move(.TREE); add_mouse_button(*ui, .LEFT, true);
            case 43; add_mouse_button(*ui, .LEFT, false);
            case 45; move(.LIST); add_mouse_wheel(*ui, -3);
            case 48; add_mouse_button(*ui, .LEFT, true);
            case 49; add_mouse_button(*ui, .LEFT, false);
            case 51; move(.TAB); add_mouse_button(*ui, .LEFT, true);
            case 52; add_mouse_button(*ui, .LEFT, false);
            case 55; add_focus(*ui, false);
        }

        begin_frame(*ui, 800, 600);
        set_next_window_position(.{ 20, 20 });
        set_next_window_size(.{ 360, 560 });
        window("Widgets", #code {
            menu_bar(#code { menu("File", #code { menu_item("Open", "Ctrl+O"); }); });
            text("Frame %1 of %2: %3%4", frame, FRAMES, formatFloat(frame * 1.5, trailing_width = 2, zero_removal = .NO), "%");
            text_colored(.{ 1, 0.5, 0, 1 }, "Orange");
            same_line();
            text_disabled("Disabled");
            text_wrapped("A longer text that does not fit on one line of this window, so that it has to be wrapped.");
            bullet_text("Point %", 1);
            label_text("Label", "Value %", 7);
            if button("Press") clicks += 1;
            place(.BUTTON);
            same_line();
            small_button("Small");
            same_line();
            arrow_button("arrow", .RIGHT);
            checkbox("Muted", *muted);
            place(.CHECKBOX);
            same_line();
            checkbox("Flags", *flags, .BOTH);
            radio_button("Zero", *picked, 0); same_line(); radio_button("Two", *picked, 2);
            slider("Gain", *gain, 0, 1, "% dB", decimals = 2);
            place(.SLIDER);
            drag("Count", *count, 0.5, 0, 100, "% %");
            place(.DRAG);
            drag("Triple", *triple, 0.1);
            input_number("Precise", *precise, decimals = 5);
            slider("Small", *small, 0, 255);
            combo("Shape", *shape);
            place(.COMBO);
            input_text("Name", *name, hint = "nobody");
            place(.FIELD);
            color_edit("Color", *color);
            progress_bar(0.4);
            plot_lines("Wave", wave, 0, 1, .{ 0, 40 });
            open := begin_tree_node("Tree");
            place(.TREE);
            if open { defer end_tree_node(); text("Leaf"); }
        }, flags = .MENU_BAR);

        set_next_window_position(.{ 400, 20 });
        set_next_window_size(.{ 380, 560 });
        window("More", #code {
            table("table", 3, #code {
                table_column("Name"); table_column("Size", .WIDTH_FIXED, 60); table_column("Note");
                table_headers();
                for 0..3 {
                    // C++'s int has 4 bytes, and with_id's 8, so the raw call keeps the hashes of both the same.
                    C.PushIDInt(cast(s32) it);
                    defer C.PopID();
                    table_next_column(); text("Row %", it);
                    table_next_column(); text("%", it * 100);
                    table_next_column(); small_button("x");
                }
            }, .BORDERS | .ROW_BG | .SORTABLE);
            child("list", #code { for visible_rows(1000) text("Line %", it); }, .{ 0, 120 }, .BORDERS);
            place(.LIST);
            tab_bar("tabs", #code {
                tab_item("One", #code { text("First page"); });
                second := begin_tab_item("Two");
                place(.TAB);
                if second { defer end_tab_item(); text("Second page"); }
            });
            disabled_if(true, #code { button("Can't", .{ 100, 0 }); });
            with_style_color(.BUTTON, .{ 0.6, 0, 0, 1 }, #code {
                with_style_var(.FRAME_ROUNDING, 6.0, #code {
                    with_style_var(.FRAME_PADDING, Vector2.{ 12, 6 }, #code { button("Styled"); });
                });
            });

            p := cursor_position();
            list := window_draw_list();
            blue := Vector4.{ 0.3, 0.5, 1, 0.8 };
            draw_line(list, .{ p.x, p.y + 0.5 }, .{ p.x + 80, p.y + 40 }, blue, 2);
            draw_rect(list, .{ p.x + 90, p.y }, .{ p.x + 130, p.y + 40 }, blue, 5, 3);
            draw_rect_filled(list, .{ p.x + 140, p.y }, .{ p.x + 180, p.y + 40 }, blue, 8);
            draw_circle(list, .{ p.x + 210, p.y + 20 }, 18, blue, 2);
            draw_circle_filled(list, .{ p.x + 255, p.y + 20 }, 18, blue);
            draw_triangle_filled(list, .{ p.x + 280, p.y + 40 }, .{ p.x + 300, p.y }, .{ p.x + 320, p.y + 40 }, blue);
            draw_bezier(list, .{ p.x, p.y + 60 }, .{ p.x + 60, p.y }, .{ p.x + 60, p.y + 120 }, .{ p.x + 120, p.y + 60 }, blue, 1.5);
            star := Vector2.[ .{ p.x + 140, p.y + 50 }, .{ p.x + 180, p.y + 90 }, .{ p.x + 140, p.y + 70 }, .{ p.x + 130, p.y + 90 } ];
            draw_polygon_filled(list, star, blue);
            draw_lines(list, star, blue, 1, .CLOSED);
            draw_text(list, .{ p.x + 200, p.y + 60 }, blue, "On the draw list");
        });

        drawn := end_frame(*ui);
        for texture_requests(drawn) finish_texture(it, 1);

        corners := 0;
        h: u64 = 0xcbf2_9ce4_8422_2325;
        draws := draw_commands(drawn);
        for draws {
            head := s64.[ it.x0, it.y0, it.x1, it.y1, cast(s64) texture_id(it.texture), it.indices.count ];
            h = hash_bytes(h, head.data, size_of(type_of(head)));
            corners += it.indices.count;
        }
        for draw: draws for draw.indices h = hash_bytes(h, *draw.vertices[it], size_of(Imgui_Vertex));

        want_commands := take(*rest, s64);
        want_corners := take(*rest, s64);
        want_hash := take(*rest, u64);
        expect_equal(draws.count, want_commands, tprint("commands in frame %", frame));
        expect_equal(corners, want_corners, tprint("corners in frame %", frame));
        #if OS == .LINUX && CPU == .X64 {
            expect_equal(h, want_hash, tprint("what's drawn in frame %", frame));
        } else {
            if h == want_hash same_hashes += 1;
        }

        if frame == FRAMES - 1 {
            for draws {
                head := s64.[ it.x0, it.y0, it.x1, it.y1, cast(s64) texture_id(it.texture), it.indices.count ];
                for number: head expect_equal(number, take(*rest, s64));
            }
            worst: float;
            wrong_colors := 0;
            for draw: draws for index: draw.indices {
                have := draw.vertices[index];
                want := take(*rest, Imgui_Vertex);
                worst = max_or_nan(worst, abs(have.position.x - want.position.x));
                worst = max_or_nan(worst, abs(have.position.y - want.position.y));
                // 1/4000 of a texture is less than its smallest part here.
                worst = max_or_nan(worst, abs(have.uv.x - want.uv.x) * 40);
                worst = max_or_nan(worst, abs(have.uv.y - want.uv.y) * 40);
                if have.color != want.color wrong_colors += 1;
            }
            assert_that(worst, less_than(0.01));
            expect_equal(wrong_colors, 0);
        }
    }

    #if !(OS == .LINUX && CPU == .X64) print("dear-imgui: % of % frames are drawn exactly as on linux-x64\n", same_hashes, FRAMES);
    expect_equal(gain, take(*rest, float32));
    expect_equal(cast(s64) count, take(*rest, s64));
    expect_equal(cast(s64) muted, take(*rest, s64));
    expect_equal(cast(s64) shape, take(*rest, s64));
    expect_equal(clicks, take(*rest, s64));
    name_count := take(*rest, s64);
    expect_equal(rest.count, name_count);
    expect_equal(name, rest);
    // And that the script did something at all.
    expect_equal(clicks, 1);
    expect(muted);
    expect_equal(shape, Shape.SQUARE);
    expect_equal(name, "Ada Lövelace 100");
    assert_that(gain, greater_than(0.3));
    expect(count != 3);
} @test
