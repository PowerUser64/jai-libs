// Shaping inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#import "Basic";
#import "Extensions/Testing";
#import "kbtextshape";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libkbtextshape.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    // The glyph count and width of "office" in tests/fonts/latin.ttf, worked out while compiling.
    AT_COMPILE_TIME :: #run compile_time_shape();

    compile_time_shape :: () -> [2] int {
        shaper: Shaper;
        defer close(*shaper);
        _, error := add_font_file(*shaper, tprint("%fonts/latin.ttf", #filepath));
        assert(error == "", error);
        shaped, shape_error := shape(*shaper, "office");
        defer free_shaped_text(*shaped);
        assert(shape_error == "", shape_error);
        return .[shaped.glyphs.count, total_advance(shaped.glyphs)];
    }

    shapes_at_compile_time :: (t: *Test) {
        shaper: Shaper;
        defer close(*shaper);
        add_font_file(*shaper, tprint("%fonts/latin.ttf", #filepath));
        shaped, _ := shape(*shaper, "office");
        defer free_shaped_text(*shaped);
        expect_equal(AT_COMPILE_TIME[0], 4); // o, the ffi ligature, c, e
        expect_equal(AT_COMPILE_TIME[1], total_advance(shaped.glyphs));
    } @test
}
