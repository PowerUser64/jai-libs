// The smallest use: three frames of a window that nobody sees, with what's in them printed. For one on the screen, see examples/tool.jai, and for a picture, examples/picture.jai.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "dear-imgui";

main :: () {
    ui := create_imgui();
    defer close(*ui);

    gain: float = 0.25;
    for frame: 1..3 {
        begin_frame(*ui, 400, 300);
        window("Mixer", #code {
            text("Frame % of %", frame, 3);
            slider("Gain", *gain, 0, 1);
            if button("Reset") gain = 0.25;
        });
        drawn := end_frame(*ui);

        triangles := 0;
        for draw_commands(drawn) triangles += it.indices.count / 3;
        print("frame %: % triangles\n", frame, triangles);
    }
    print("Dear ImGui %\n", imgui_version());
}
