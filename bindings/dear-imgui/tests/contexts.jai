// Several interfaces in one program, as when a host shows two editors of a plugin: in turns, one inside the frame of another, and on threads of their own.
#import "Basic";
#import "Thread";
#import "Extensions/Testing";
#import "dear-imgui";
#import "dear-imgui/software";

Editor :: struct {
    ui: Imgui;
    canvas: Imgui_Canvas;
    number: int;
    value: float;
    clicks: int;
    button_at: Rect;
    checksum: u64;
}

open_editor :: (editor: *Editor, number: int) {
    editor.ui = create_imgui(.{ theme = ifx number % 2 then .LIGHT else .DARK });
    editor.canvas = make_canvas(200, 150);
    editor.number = number;
    editor.value = number * 0.1;
}

close_editor :: (editor: *Editor) {
    close(*editor.ui);
    free_canvas(*editor.canvas);
}

show_editor :: (editor: *Editor) {
    set_next_window_position(.{});
    set_next_window_size(.{ 200, 150 });
    window("Editor", #code {
        text("Number %", editor.number);
        slider("Value", *editor.value, 0, 1);
        if button("Click") editor.clicks += 1;
        editor.button_at = last_rect();
    });
}

// One click on the button in 12 frames.
click_script :: (editor: *Editor, frame: int) {
    if frame == 3 move_to(*editor.ui, editor.button_at);
    if frame == 5 add_mouse_button(*editor.ui, .LEFT, true);
    if frame == 7 add_mouse_button(*editor.ui, .LEFT, false);
}

finish_editor :: (editor: *Editor) {
    clear_canvas(*editor.canvas, .{ 0, 0, 0, 1 });
    draw_frame(*editor.canvas, end_frame(*editor.ui));
    for editor.canvas.pixels editor.checksum = editor.checksum * 31 + it;
}

run_editor_alone :: (number: int) -> u64 {
    editor: Editor;
    open_editor(*editor, number);
    defer close_editor(*editor);
    for frame: 0..11 {
        click_script(*editor, frame);
        begin_frame(*editor.ui, 200, 150);
        show_editor(*editor);
        finish_editor(*editor);
    }
    assert(editor.clicks == 1);
    return editor.checksum;
}

// Each looks exactly as if the other weren't there.
two_interfaces_take_turns :: (t: *Test) {
    a, b: Editor;
    open_editor(*a, 1);
    open_editor(*b, 2);
    defer close_editor(*b);
    defer close_editor(*a);
    for frame: 0..11 {
        click_script(*a, frame);
        begin_frame(*a.ui, 200, 150);
        show_editor(*a);
        finish_editor(*a);

        click_script(*b, frame);
        begin_frame(*b.ui, 200, 150);
        show_editor(*b);
        finish_editor(*b);
    }
    expect_equal(a.checksum, run_editor_alone(1));
    expect_equal(b.checksum, run_editor_alone(2));
    expect(a.checksum != b.checksum);
} @test

// After the inner one's end_frame, calls go to the outer one again. Input for one doesn't reach the other.
a_frame_inside_a_frame :: (t: *Test) {
    a, b: Editor;
    open_editor(*a, 1);
    open_editor(*b, 2);
    defer close_editor(*b);
    defer close_editor(*a);
    for frame: 0..11 {
        click_script(*a, frame);
        begin_frame(*a.ui, 200, 150);
        begin_frame(*b.ui, 200, 150);
        show_editor(*b);
        finish_editor(*b);
        show_editor(*a);
        finish_editor(*a);
    }
    expect_equal(a.checksum, run_editor_alone(1));
    expect_equal(a.clicks, 1);
    expect_equal(b.clicks, 0);
    expect(C.GetCurrentContext() == null);
} @test

// Closing one in the frame of another leaves that one current.
closing_one_leaves_the_other :: (t: *Test) {
    a, b: Editor;
    open_editor(*a, 1);
    open_editor(*b, 2);
    defer close_editor(*a);
    for 1..2 {
        begin_frame(*a.ui, 200, 150);
        show_editor(*a);
        close_editor(*b);
        text("still here");
        finish_editor(*a);
    }
} @test

THREADS :: 6;
ROUNDS :: 20;

// Each thread opens, uses and closes interfaces of its own, all at the same time, the built-in font's unpacking and the first letters' drawing included. Each must look as it does alone.
threads_work_on_an_interface_each :: (t: *Test) {
    Work :: struct { thread: Thread; number: int; want: u64; wrong: int; done: int; }
    work: [THREADS] Work;
    for * work { it.number = it_index; it.want = run_editor_alone(it_index); }
    for * work {
        thread_init(*it.thread, (thread: *Thread) -> s64 {
            w := cast(*Work) thread.data;
            for 1..ROUNDS {
                if run_editor_alone(w.number) != w.want w.wrong += 1;
                w.done += 1;
                reset_temporary_storage();
            }
            return 0;
        });
        it.thread.data = it;
    }
    for * work thread_start(*it.thread);
    for * work { thread_is_done(*it.thread, -1); thread_deinit(*it.thread); }
    for work {
        expect_equal(it.done, ROUNDS);
        expect_equal(it.wrong, 0);
    }
} @test

// An interface made on one thread and used on others: the mistake handler and the clipboard's procedures run with the context of the thread that uses it, and its temporary storage.
// One thread uses it within a frame, and another outside of frames, with make_current and the raw API.
Seen :: struct { thread_index: u32; temporary_storage: *Temporary_Storage; }
seen_mistake, seen_get, seen_set: Seen;
seen_now :: () -> Seen { return .{ context.thread_index, context.temporary_storage }; }

callbacks_run_on_the_thread_that_uses_it :: (t: *Test) {
    Work :: struct { thread: Thread; ui: *Imgui; raw: bool; seen: Seen; pasted: string; }
    ui := create_imgui(.{ mistake_handler = (message: string) { seen_mistake = seen_now(); } });
    defer close(*ui);
    clipboard := "from the clipboard";
    set_clipboard(*ui, *clipboard, (text: *string) -> string { seen_get = seen_now(); return text.*; }, (text: *string, value: string) { seen_set = seen_now(); });

    run :: (work: *Work) {
        seen_mistake, seen_get, seen_set = .{}, .{}, .{};
        thread_init(*work.thread, (thread: *Thread) -> s64 {
            w := cast(*Work) thread.data;
            w.seen = seen_now();
            if w.raw {
                make_current(w.ui);
                C.SetClipboardText("raw");
                w.pasted = copy_string(to_string(C.GetClipboardText()));
                C.SetCurrentContext(null);
            } else {
                begin_frame(w.ui, 200, 150);
                set_clipboard_text("copied");
                w.pasted = copy_string(clipboard_text());
                begin_window("never ended");
                end_frame(w.ui);
            }
            return 0;
        });
        work.thread.data = work;
        thread_start(*work.thread);
        thread_is_done(*work.thread, -1);
        thread_deinit(*work.thread);
    }
    check :: (work: Work, seen: Seen, what: string) #expand {
        expect_equal(seen.thread_index, work.seen.thread_index, tprint("thread of %", what));
        expect(seen.temporary_storage == work.seen.temporary_storage, tprint("temporary storage of %", what));
    }

    in_frame := Work.{ ui = *ui };
    run(*in_frame);
    defer free(in_frame.pasted);
    expect_equal(in_frame.pasted, "from the clipboard");
    check(in_frame, seen_mistake, "the mistake handler");
    check(in_frame, seen_get, "get, in a frame");
    check(in_frame, seen_set, "set, in a frame");

    raw := Work.{ ui = *ui, raw = true };
    run(*raw);
    defer free(raw.pasted);
    expect_equal(raw.pasted, "from the clipboard");
    check(raw, seen_get, "get, raw");
    check(raw, seen_set, "set, raw");

    main := seen_now();
    expect(in_frame.seen.thread_index != main.thread_index && raw.seen.thread_index != main.thread_index && raw.seen.thread_index != in_frame.seen.thread_index, "each has a thread of its own");
} @test
