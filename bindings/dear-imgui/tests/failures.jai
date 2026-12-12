// What happens when a check inside Dear ImGui fails: the program gets a message and ends. It must never go on, as the code after a check counts on it. So this is tried in a process of its own.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "dear-imgui";
#if OS == .LINUX || OS == .MACOS Posix :: #import "POSIX";

#if OS == .LINUX || OS == .MACOS {
    // Calls `f` in a child process, whose output goes to a pipe. Returns the output and whether the child reached its end, which is the line "went on".
    in_a_child :: (f: ()) -> output: string, went_on: bool, aborted: bool {
        ends: [2] s32;
        assert(Posix.pipe(*ends) == 0);
        child := Posix.fork();
        assert(child >= 0);
        if child == 0 {
            Posix.close(ends[0]);
            Posix.dup2(ends[1], 1);
            Posix.dup2(ends[1], 2);
            f();
            line := "went on\n";
            Posix.write(1, line.data, cast(u64) line.count);
            Posix._exit(0);
        }
        Posix.close(ends[1]);
        builder: String_Builder;
        builder.allocator = temp;
        while true {
            buffer: [4096] u8;
            count := Posix.read(ends[0], buffer.data, buffer.count);
            if count <= 0 break;
            part: string;
            part.data = buffer.data;
            part.count = count;
            append(*builder, part);
        }
        Posix.close(ends[0]);
        status: s32;
        Posix.waitpid(child, *status, 0);
        output := builder_to_string(*builder);
        return output, contains(output, "went on"), status != 0;
    }

    // Two conditions at once are a mistake that Dear ImGui doesn't repair. The call would go through if its check returned, so this shows that it doesn't.
    fail_a_check :: () {
        ui := create_imgui();
        begin_frame(*ui, 100, 100);
        C.SetNextWindowPos(.{ 1, 1 }, 3, .{});
    }

    // The same with an assertion handler that says to go on.
    fail_a_check_and_want_to_go_on :: () {
        context.assertion_failed = (loc: Source_Code_Location, message: string) -> bool {
            print("ignored: %\n", message);
            return false;
        };
        fail_a_check();
    }

    failed_checks_end_the_program :: (t: *Test) {
        output, went_on, ended := in_a_child(fail_a_check);
        defer free(output);
        expect(!went_on, output);
        expect(ended);
        expect(contains(output, "a check inside Dear ImGui failed"), output);
        expect(contains(output, "cond == 0 || ImIsPowerOfTwo(cond)"), output);      // the check itself
        expect(contains(output, "(imgui.cpp:"), output);

        ignored, also_went_on, also_ended := in_a_child(fail_a_check_and_want_to_go_on);
        defer free(ignored);
        expect(contains(ignored, "ignored: dear-imgui: a check"), ignored);
        expect(!also_went_on, ignored);
        expect(also_ended);
    } @test

    // Without a handler for mistakes, one that Dear ImGui can repair stops the program too.
    leave_a_window_open :: () {
        ui := create_imgui();
        begin_frame(*ui, 100, 100);
        begin_window("Left open");
        end_frame(*ui);
    }

    mistakes_stop_the_program_by_default :: (t: *Test) {
        output, went_on, ended := in_a_child(leave_a_window_open);
        defer free(output);
        expect(!went_on && ended, output);
        expect(contains(output, "Missing End()"), output);
        expect(contains(output, "Left open"), output);
    } @test
}

// Dear ImGui trusts a font's bytes, so this library looks at them first.
bytes_that_arent_a_font_are_refused :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    good := Fonts.FONT_NOTO_SANS_DATA;
    tries := string.["", "x", "not a font at all, but long enough to be one", "\x00\x01\x00\x00\xff\xff\x00\x00\x00\x00\x00\x00", slice(good, 0, 100), slice(good, 0, good.count - 1000)];
    for tries {
        font, error := add_font(*ui, it);
        expect(error.count > 0 && font.raw == null, tprint("font % of % bytes", it_index, it.count));
    }
    _, error := add_font_file(*ui, "/nowhere/at/all.ttf");
    expect(contains(error, "/nowhere/at/all.ttf"));

    // And it still works after that.
    font, good_error := add_font(*ui, good, 20);
    expect_equal(good_error, "");
    run_frames(*ui, 2, #code {
        with_font(font, 20, #code { expect_equal(line_height(), 20.0); });
    });
} @test

Fonts :: #import "font";
