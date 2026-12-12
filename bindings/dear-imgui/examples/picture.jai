// Draws an interface into a picture, with no window, graphics card or X server: examples/picture.ppm, which most image viewers open.
//   jaic examples/picture.jai -import_dir .. -exe examples/picture.bin && ./examples/picture.bin [file]
#import "Basic";
#import "File";
#import "Math";
#import "dear-imgui";
#import "dear-imgui/software";

Shape :: enum { SINE; SAW; SQUARE; NOISE; }
Extras :: enum_flags u32 { CHORUS; REVERB; DELAY; }

main :: () {
    WIDTH :: 640;
    HEIGHT :: 400;
    args := get_command_line_arguments();
    path := ifx args.count > 1 then args[1] else tprint("%picture.ppm", #filepath);

    ui := create_imgui();
    defer close(*ui);
    canvas := make_canvas(WIDTH, HEIGHT);
    defer free_canvas(*canvas);

    shape := Shape.SAW;
    extras := Extras.CHORUS | .DELAY;
    cutoff: float = 1200;
    gain: float = -6;
    tint := color_from_hex(0x4FA3FF);
    wave: [120] float;

    // Two frames: Dear ImGui measures a window that's new, and shows it from the second on.
    for frame: 1..2 {
        for * wave it.* = sin(it_index * 0.11) * exp(-it_index * 0.015);

        begin_frame(*ui, WIDTH, HEIGHT);
        set_next_window_position(.{ 20, 20 });
        set_next_window_size(.{ 330, 360 });
        window("Synthesizer", #code {
            combo("Shape", *shape);
            slider("Cutoff", *cutoff, 20, 20_000, "% Hz", decimals = 0, flags = .LOGARITHMIC);
            slider("Gain", *gain, -60, 6, "% dB", decimals = 1);
            color_edit("Color", *tint);
            separator_text("Extras");
            for Extras.[.CHORUS, .REVERB, .DELAY] {
                checkbox(tprint("%", it), *extras, it);
                same_line();
            }
            new_line();
            plot_lines("Wave", wave, -1, 1, .{ 0, 80 });

            // A drawing of our own, in the room that empty_space takes.
            corner := cursor_position();
            empty_space(.{ 200, 60 });
            list := window_draw_list();
            for 0..4 draw_circle_filled(list, corner + .{ 30.0 + it * 40, 30 }, 8.0 + it * 3, color_from_hsv(it / 5.0, 0.7, 1));
        });

        set_next_window_position(.{ 370, 20 });
        set_next_window_size(.{ 250, 200 });
        window("Presets", #code {
            table("presets", 2, #code {
                table_column("Name");
                table_column("Cutoff", .WIDTH_FIXED);
                table_headers();
                for string.["Warm pad", "Sharp lead", "Deep bass", "Bells"] {
                    table_next_column(); text(it);
                    table_next_column(); text("% Hz", 400 * (it_index + 1));
                }
            }, .ROW_BG | .BORDERS);
        });

        clear_canvas(*canvas, color_from_hex(0x20242C));
        draw_frame(*canvas, end_frame(*ui));
    }

    // A PPM is a line of text and then red, green and blue of each pixel.
    builder: String_Builder;
    print_to_builder(*builder, "P6\n% %\n255\n", WIDTH, HEIGHT);
    for canvas.pixels {
        append(*builder, cast,trunc(u8) it);
        append(*builder, cast,trunc(u8) (it >> 8));
        append(*builder, cast,trunc(u8) (it >> 16));
    }
    if !write_entire_file(path, *builder) {
        print("can't write %\n", path);
        exit(1);
    }
    print("wrote %\n", path);
}
