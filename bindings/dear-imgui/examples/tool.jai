// A small tool in a window: a list of tasks in a table that sorts, with a field to add some.
//   jaic examples/tool.jai -import_dir .. -exe examples/tool.bin && ./examples/tool.bin
// With a number, it closes itself after so many frames.
#import "Basic";
#import "Math";
#import "Sort";
#import "String";
#import "dear-imgui";
#import "dear-imgui/app";

Priority :: enum { LOW; NORMAL; HIGH; }

Task :: struct {
    name: string;       // ours, from context.allocator
    priority: Priority;
    done: bool;
}

tasks: [..] Task;

main :: () {
    args := get_command_line_arguments();
    frames := ifx args.count > 1 then string_to_int(args[1]) else -1;

    app, error := open_app("Tasks", 720, 480);
    if error { print("%\n", error); exit(1); }
    defer close(*app);

    add("Write the parser", .HIGH);
    add("Water the plants", .NORMAL);
    add("Read about tables", .LOW);

    new_name: string;
    defer free(new_name);
    new_priority := Priority.NORMAL;
    hide_done := false;
    focus_the_field := true;

    while next_frame(*app) {
        if frames >= 0 { if frames == 0 break; frames -= 1; }

        // One window over everything, without a frame of its own.
        set_next_window_position(.{});
        set_next_window_size(.{ cast(float) app.width, cast(float) app.height });
        window("Tasks", #code {
            menu_bar(#code {
                menu("View", #code { menu_item("Hide what's done", "", *hide_done); });
            });

            // Enter adds the task, and so does the button.
            with_item_width(-220, #code {
                if focus_the_field { set_keyboard_focus_here(); focus_the_field = false; }
                entered := input_text("##name", *new_name, hint = "Something to do", flags = .ENTER_RETURNS_TRUE);
                same_line();
                set_next_item_width(100);
                combo("##priority", *new_priority);
                same_line();
                if button("Add") || entered {
                    if trim(new_name) {
                        add(trim(new_name), new_priority);
                        free(new_name);
                        new_name = "";
                    }
                    focus_the_field = true;
                }
            });

            show_tasks(hide_done);
            done := 0;
            for tasks if it.done done += 1;
            text_disabled("% of % done", done, tasks.count);
        }, flags = .NO_DECORATION | .NO_MOVE | .MENU_BAR | .NO_SAVED_SETTINGS);
    }
}

show_tasks :: (hide_done: bool) {
    remove_at := -1;
    table("tasks", 4, #code {
        table_column("Done", .WIDTH_FIXED);
        table_column("Task", .WIDTH_STRETCH | .DEFAULT_SORT);
        table_column("Priority", .WIDTH_FIXED);
        table_column("##remove", .WIDTH_FIXED | .NO_SORT);
        table_freeze(0, 1);
        table_headers();

        sort := table_sort();
        if sort.changed && sort.column >= 0 sort_tasks(sort);

        for * tasks {
            if hide_done && it.done continue;
            with_id(it_index, #code {
                table_next_column(); checkbox("##done", *it.done);
                table_next_column(); align_text_to_widgets(); if it.done text_disabled(it.name); else text(it.name);
                table_next_column(); set_next_item_width(100); combo("##priority", *it.priority);
                table_next_column(); if small_button("Remove") remove_at = it_index;
            });
        }
    }, .SORTABLE | .ROW_BG | .BORDERS | .SCROLL_Y, size = .{ 0, -30 });

    if remove_at >= 0 {
        free(tasks[remove_at].name);
        array_ordered_remove_by_index(*tasks, remove_at);
    }
}

add :: (name: string, priority: Priority) {
    array_add(*tasks, .{ copy_string(name), priority, false });
}

sort_tasks :: (sort: Imgui_Table_Sort) {
    if sort.column == {
        case 0; quick_sort(tasks, (a: Task, b: Task) -> int { return (cast(int) a.done) - (cast(int) b.done); });
        case 1; quick_sort(tasks, (a: Task, b: Task) -> int { return compare_strings(a.name, b.name); });
        case 2; quick_sort(tasks, (a: Task, b: Task) -> int { return (cast(int) a.priority) - (cast(int) b.priority); });
    }
    if sort.direction == .DESCENDING {
        for 0..tasks.count / 2 - 1 swap(*tasks[it], *tasks[tasks.count - 1 - it]);
    }
}
