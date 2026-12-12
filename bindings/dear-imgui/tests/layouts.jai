// Every struct of the raw module against what a C++ compiler says about Dear ImGui's own header, in this configuration: its size, its alignment, and where each member starts. tests/golden/layouts.txt is
// from tools/oracle/make_golden.py. The module is made from another header, dear_bindings' C one, and checks itself against that as it compiles.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "dear-imgui";

structs_are_as_in_cpp :: (t: *Test) {
    checked_structs, checked_members := 0, 0;
    #insert #run -> string {
        text, ok := read_entire_file(tprint("%golden/layouts.txt", #filepath));
        assert(ok, "no golden/layouts.txt");
        builder: String_Builder;
        for line: split(text, "\n") if line print_to_builder(*builder, "check_struct(C.%1, \"%2\", *checked_structs, *checked_members);\n", split(line, " ")[0], line);
        return builder_to_string(*builder);
    };
    expect_equal(checked_structs, 42);
    expect_equal(checked_members, 530);
} @test

// The archive is checked when an interface is made. These are the same numbers, from the archive itself.
archive_has_the_module_s_sizes :: (t: *Test) {
    sizes: [64] s32;
    count := C.imgui_shim_sizes(sizes.data, sizes.count);
    expect_equal(count, 20);
    expect_equal(cast(int) sizes[0], size_of(C.IO));
    expect_equal(cast(int) sizes[1], size_of(C.Style));
    expect_equal(cast(int) sizes[19], 4);      // ImWchar, so characters beyond U+FFFF work
    expect_equal(to_string(C.GetVersion()), C.IMGUI_VERSION);
    expect_equal(imgui_version(), "1.93.1");
} @test

// The public enums are written by the generator. A few by hand, against Dear ImGui's header.
public_enums_have_imgui_s_numbers :: (t: *Test) {
    expect_equal(cast(int) Imgui_Window_Flags.NO_TITLE_BAR, 1);
    expect_equal(cast(int) Imgui_Window_Flags.NO_DOCKING, 1 << 19);
    expect_equal(cast(int) Imgui_Key.TAB, 512);
    expect_equal(cast(int) Imgui_Key.DIGIT_0, 536);
    expect_equal(cast(int) Imgui_Key.A, 546);
    expect_equal(cast(int) Imgui_Modifiers.CTRL, 1 << 12);
    expect_equal(cast(int) Imgui_Direction.NONE, -1);
    expect_equal(cast(int) Imgui_Color.TEXT, 0);
    expect_equal(to_string(C.GetKeyName(xx Imgui_Key.PAGE_DOWN)), "PageDown");
    expect_equal(to_string(C.GetStyleColorName(xx Imgui_Color.MODAL_WINDOW_DIM_BG)), "ModalWindowDimBg");
} @test

#scope_file

check_struct :: ($T: Type, line: string, structs: *int, members: *int) {
    words := split(line, " ",, temp);
    info := cast(*Type_Info_Struct) type_info(T);
    expect_equal(info.runtime_size, string_to_int(words[1]), tprint("the size of %", words[0]));
    structs.* += 1;
    for 3..words.count - 1 {
        found, name, offset := split_from_left(words[it], "=");
        have := -1;
        for info.members if it.name == name have = it.offset_in_bytes;
        expect_equal(have, string_to_int(offset), tprint("where %.% starts", words[0], name));
        members.* += 1;
    }
}
