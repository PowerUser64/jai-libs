// The GUI with no window: rendering against golden images, and widgets against synthetic input.
//
// Golden images are in tests/golden/, as QOI. A render must match exactly: the renderer uses only IEEE-rounded
// arithmetic and its own polynomials for angles, never libm, so every platform gives the same pixels. On a mismatch,
// or with no golden, the test fails and writes <name>.actual.qoi and .png beside it; if the change was meant, look at
// the PNG and copy the .qoi over the golden.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Extensions/Testing";
#import "audio-plugin";
#import "audio-plugin/gui";

Gui_Shape :: enum s32 { SOFT; HARD; FOLDED; }

Gui_Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.gui", name = "GUI Tester", vendor = "jai-libs"};
    gain_db: float = -6;      @Param(name=Gain,min=-60,max=12,unit=dB)
    mix: float = 0.5;         @Param(min=0,max=1,digits=2)
    shape := Gui_Shape.HARD;  @Param
    steps: s32 = 3;           @Param(min=0,max=10)
    enabled := true;          @Param
    meter: float = 0.25;      @Param(readonly)
    secret: float;            @Param(hidden)
    process :: (t: *Gui_Tester, b: *Process_Block) {}
}

Custom_Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.gui-custom", name = "Custom", vendor = "jai-libs"};
    drive: float = 0.3;       @Param(min=0,max=1)
    on := false;              @Param
    EDITOR_SIZE :: int.[260, 110];
    editor :: (t: *Custom_Tester, ui: *Ui) {
        clear(ui.canvas, ui.theme.header);
        label(ui, 10, 8, "CUSTOM LAYOUT", ui.theme.accent);
        knob(ui, "drive", 20, 24);
        toggle(ui, "on", 120, 18);
        slider(ui, "drive", 120, 66, 80);
    }
    process :: (t: *Custom_Tester, b: *Process_Block) {}
}

// A stand-in for an adapter: values in an array, and a log of the edits.
Fake_Host :: struct {
    values: [16] float64;
    log: [..] string;
}

fake_begin :: (data: *void, index: int) { h := cast(*Fake_Host) data; array_add(*h.log, tprint("begin %", index)); }
fake_perform :: (data: *void, index: int, value: float64) { h := cast(*Fake_Host) data; h.values[index] = value; array_add(*h.log, tprint("perform % %", index, value)); }
fake_end :: (data: *void, index: int) { h := cast(*Fake_Host) data; array_add(*h.log, tprint("end %", index)); }
fake_value :: (data: *void, index: int) -> float64 { return (cast(*Fake_Host) data).values[index]; }

make_test_editor :: (class: *Plugin_Class, host: *Fake_Host, scale := 1.0) -> *Editor, *Plugin_Instance {
    host.log.allocator = temp;
    instance := create_instance(class);
    for class.params host.values[it_index] = it.default_value;
    e := create_editor(instance, .{host, fake_begin, fake_perform, fake_end, fake_value}, scale);
    return e, instance;
}

expect_golden :: (c: Canvas, name: string, loc := #caller_location) {
    dir := tprint("%golden", #filepath);
    path := tprint("%/%.qoi", dir, name);
    bytes, ok := read_entire_file(path, log_errors = false,, temp);
    if ok {
        golden, error := decode_qoi(cast([] u8) bytes,, temp);
        if !error && golden.width == c.width && golden.height == c.height {
            differ := 0;
            first := -1;
            for c.pixels if it != golden.pixels[it_index] { differ += 1; if first < 0 first = it_index; }
            if !differ return;
            expect(false, tprint("% differs from its golden in % pixels, the first at (%, %)", name, differ, first % c.width, first / c.width), loc = loc);
        } else {
            expect(false, tprint("% is %x%, its golden % (%)", name, c.width, c.height, ifx error then "can't be read" else tprint("%x%", golden.width, golden.height), error), loc = loc);
        }
    } else {
        expect(false, tprint("% has no golden image at %", name, path), loc = loc);
    }
    make_directory_if_it_does_not_exist(dir);
    write_entire_file(tprint("%/%.actual.qoi", dir, name), cast(string) encode_qoi(c,, temp));
    write_entire_file(tprint("%/%.actual.png", dir, name), cast(string) encode_png(c,, temp));
}

primitives_render_the_golden_image :: (t: *Test) {
    c := make_canvas(160, 96);
    defer free_canvas(*c);
    clear(*c, rgb(20, 22, 26));
    fill_rect(*c, 4, 4, 30, 20, rgb(200, 60, 60));
    fill_rounded_rect(*c, 40.25, 4.5, 50, 24, 8, rgb(60, 180, 90));
    fill_circle(*c, 120.5, 18, 13.3, rgb(80, 120, 220));
    draw_line(*c, 6, 40, 70, 60, 3.5, rgb(240, 200, 80));
    draw_arc(*c, 110, 60, 22, 5, -0.75 * PI64, 0.4 * PI64, rgb(79, 179, 232));
    draw_text(*c, 6, 76, "Jai 0.5 dB!", rgb(230, 230, 230), 1);
    draw_text(*c, 96, 82, "x2", rgb(230, 230, 230), 2);
    expect_golden(c, "primitives");
} @test

deterministic_math_is_close_to_libm :: (t: *Test) {
    // Not compared with libm to the bit, only to the accuracy the renderer needs; the point is that det_* are the
    // same everywhere, which the golden images check.
    for i: 0..100 {
        x: float64 = -7.0 + i * 0.14;
        expect(below(abs(det_sin(x) - sin(x)), 1.0e-9), tprint("det_sin(%)", x));
        expect(below(abs(det_cos(x) - cos(x)), 1.0e-9), tprint("det_cos(%)", x));
        y := det_sin(x * 1.3);
        z := det_cos(x * 0.7);
        expect(below(abs(det_atan2(y, z) - atan2(y, z)), 2.0e-5), tprint("det_atan2(%, %)", y, z));
    }
}  @test

qoi_round_trips :: (t: *Test) {
    c := make_canvas(37, 11);
    defer free_canvas(*c);
    for * c.pixels it.* = cast(u32) ((it_index * 2654435761) & 0xFFFFFF);
    for 100..150 c.pixels[it] = 0x123456;     // a run
    bytes := encode_qoi(c);
    defer array_free(bytes);
    d, error := decode_qoi(bytes);
    defer free_canvas(*d);
    expect_equal(error, "");
    expect(d.width == 37 && d.height == 11);
    same := true;
    for c.pixels if d.pixels[it_index] != it same = false;
    expect(same, "QOI changed a pixel");
    _, bad := decode_qoi(cast([] u8) "not an image at all, really");
    expect(bad != "");
} @test

generic_editor_renders_the_golden_image :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    // Six visible parameters (the hidden one is left out) in rows of four.
    expect(e.width == 4 * 100 + 20 && e.height == 34 + 2 * 108 + 10, tprint("% x %", e.width, e.height));
    render(e);
    expect_golden(e.canvas, "generic_editor");
} @test

generic_editor_renders_at_twice_the_scale :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host, 2);
    defer { destroy_editor(e); destroy_instance(instance); }
    expect(e.canvas.width == 2 * e.width && e.canvas.height == 2 * e.height);
    render(e);
    expect_golden(e.canvas, "generic_editor_2x");
} @test

custom_editor_renders_the_golden_image :: (t: *Test) {
    class := make_plugin_class(Custom_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    expect(e.width == 260 && e.height == 110);
    render(e);
    expect_golden(e.canvas, "custom_editor");
} @test

// The 8x8 bitmap font, the fallback: it draws exactly as editors did before TrueType text (these goldens are the
// earlier generic_editor, generic_editor_2x and custom_editor images, unchanged).
bitmap_text_renders_as_before :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    for scale: float.[1, 2] {
        host: Fake_Host;
        e, instance := make_test_editor(*class, *host, scale);
        defer { destroy_editor(e); destroy_instance(instance); }
        e.ui.text_style = .BITMAP;
        render(e);
        expect_golden(e.canvas, ifx scale == 1 then "generic_editor_bitmap" else "generic_editor_2x_bitmap");      // no NaN: the loop's own scales
    }
    custom := make_plugin_class(Custom_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*custom, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    e.ui.text_style = .BITMAP;
    render(e);
    expect_golden(e.canvas, "custom_editor_bitmap");
} @test

// TrueType text at a scale between whole pixels, as a 150% screen gives: the glyphs are rasterized at 16.5 pixels
// per em, not scaled from another size.
generic_editor_renders_at_one_and_a_half :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host, 1.5);
    defer { destroy_editor(e); destroy_instance(instance); }
    render(e);
    expect_golden(e.canvas, "generic_editor_1_5x");
    width := label_width(*e.ui, "Gain");
    expect(above(width, 15) && below(width, 30), tprint("%", width));
} @test

press :: (e: *Editor, x: float64, y: float64, time := 0) { ev := Ui_Event.{kind = .PRESS, x = x, y = y, time_ms = time}; render(e, *ev); }
move :: (e: *Editor, x: float64, y: float64) { ev := Ui_Event.{kind = .MOVE, x = x, y = y}; render(e, *ev); }
release :: (e: *Editor, x: float64, y: float64) { ev := Ui_Event.{kind = .RELEASE, x = x, y = y}; render(e, *ev); }
wheel :: (e: *Editor, x: float64, y: float64, notches: float64) { ev := Ui_Event.{kind = .WHEEL, x = x, y = y, wheel = notches}; render(e, *ev); }

// The first cell's knob (Gain, -60 to 12 dB) is at x 32..88, y 56..112 in logical pixels; its centre is (60, 84).
KNOB_X :: 60.0;
KNOB_Y :: 84.0;

a_drag_moves_a_knob_by_its_distance :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    // -6 dB is 54/72 = 0.75 of the range. 50 pixels up is 50/200 = 0.25 more: the top, 12 dB.
    press(e, KNOB_X, KNOB_Y);
    move(e, KNOB_X, KNOB_Y - 20);
    move(e, KNOB_X + 30, KNOB_Y - 50);
    release(e, KNOB_X + 30, KNOB_Y - 50);
    expect_equal(host.values[0], 12.0);
    expect(host.log.count == 4, tprint("%", host.log));
    if host.log.count == 4 {
        expect_equal(host.log[0], "begin 0");
        expect_equal(host.log[1], "perform 0 1.2");      // 20 px: 0.1 of 72 dB is 7.2, from -6
        expect_equal(host.log[2], "perform 0 12");
        expect_equal(host.log[3], "end 0");
    }
    // Down 100 pixels: half the range, 36 dB, to -24 dB. A release far away still ends the gesture.
    host.log.count = 0;
    press(e, KNOB_X, KNOB_Y, time = 10000);   // long after the first press, so not a double click
    move(e, KNOB_X, KNOB_Y + 100);
    release(e, 400, 300);
    expect_equal(host.values[0], -24.0);
    expect(host.log.count == 3 && host.log[2] == "end 0", tprint("%", host.log));
} @test

wheel_and_double_click :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    // A notch is 0.02 of the range: 1.44 dB.
    wheel(e, KNOB_X, KNOB_Y, 1);
    expect(below(abs(host.values[0] - -4.56), 1.0e-9), tprint("%", host.values[0]));
    expect(host.log.count == 3 && host.log[0] == "begin 0" && host.log[2] == "end 0", tprint("%", host.log));
    // Steps (third knob, cell 4 at x 332..388): one step a notch.
    wheel(e, 360, KNOB_Y, 1);
    expect_equal(host.values[3], 4.0);
    wheel(e, 360, KNOB_Y, -1);
    wheel(e, 360, KNOB_Y, -1);
    expect_equal(host.values[3], 2.0);
    // A double click puts Gain back to its default, -6 dB.
    press(e, KNOB_X, KNOB_Y, time = 1000);
    release(e, KNOB_X, KNOB_Y);
    press(e, KNOB_X + 1, KNOB_Y, time = 1200);
    release(e, KNOB_X + 1, KNOB_Y);
    expect_equal(host.values[0], -6.0);
    // Two presses too far apart in time are two drags, not a double click.
    host.values[0] = 0;
    press(e, KNOB_X, KNOB_Y, time = 5000);
    release(e, KNOB_X, KNOB_Y);
    press(e, KNOB_X, KNOB_Y, time = 5600);
    release(e, KNOB_X, KNOB_Y);
    expect_equal(host.values[0], 0.0);
} @test

// Windows gives GetMessageTime, a signed 32 bits of milliseconds since boot: negative from 24.8 days of uptime, and
// jumping from the most positive to the most negative value then. The times here are what it would give.
double_clicks_on_a_clock_that_goes_negative_and_wraps :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    click :: (time: int) #expand {
        press(e, KNOB_X, KNOB_Y, time = time);
        release(e, KNOB_X, KNOB_Y);
    }
    // The very first press, at a negative time, in the place a press was never made at.
    MINUS_25_DAYS :: -2000000000;
    host.values[0] = 0;
    click(MINUS_25_DAYS);
    expect_equal(host.values[0], 0.0, "one click was a double click");
    // A double click still works there.
    click(MINUS_25_DAYS + 200);
    expect_equal(host.values[0], -6.0, "no double click at a negative time");
    // And it's over: long after, one click on the same spot is one click.
    host.values[0] = 0;
    click(MINUS_25_DAYS + 5000);
    expect_equal(host.values[0], 0.0, "a click long after a double click was another double click");
    // A third click soon after a double click is the start of a new pair, not a second double click.
    click(MINUS_25_DAYS + 20000);
    click(MINUS_25_DAYS + 20200);
    host.values[0] = 0;
    click(MINUS_25_DAYS + 20300);
    expect_equal(host.values[0], 0.0, "the click after a double click paired with it");
    // The wrap: the clock goes from the most positive to the most negative, so the difference is hugely negative.
    host.values[0] = 0;
    click(2147483000);
    click(-2147483000);
    expect_equal(host.values[0], 0.0, "the clock's wrap was taken for a double click");
} @test

toggles_flip_and_read_only_stays :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    // Enabled is the second row's first cell: its switch at x 38..82, y 34 + 8 + 108 + 16 + 14 = 180..202.
    press(e, 60, 190);
    release(e, 60, 190);
    expect_equal(host.values[4], 0.0);
    press(e, 60, 190, time = 3000);
    release(e, 60, 190);
    expect_equal(host.values[4], 1.0);
    // Meter is read-only (the second row's second cell): dragging it changes nothing.
    before := host.log.count;
    press(e, 160, 192);
    move(e, 160, 100);
    release(e, 160, 100);
    expect_equal(host.values[5], 0.25);
    expect_equal(host.log.count, before);
} @test

values_changed_elsewhere_redraw :: (t: *Test) {
    class := make_plugin_class(Gui_Tester);
    host: Fake_Host;
    e, instance := make_test_editor(*class, *host);
    defer { destroy_editor(e); destroy_instance(instance); }
    render(e);
    expect(!values_changed(e));
    host.values[1] = 0.9;       // as automation would
    expect(values_changed(e));
    render(e);
    expect(!values_changed(e));
} @test
