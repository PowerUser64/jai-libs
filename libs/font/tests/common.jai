// What the tests share: the fonts, embedded, and the expected values from tools/oracle (fontTools, HarfBuzz and
// FreeType, at maintainer time).
#import "Basic";
#import "Math";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "testkit";
#import "font";

#load "data/expected.jai";
#load "data/expected_freetype.jai";

SYNTHETIC_DATA :: #run read_test_file("data/synthetic.ttf");
SYNTHETIC_KERN_DATA :: #run read_test_file("data/synthetic_kern.ttf");
SYNTHETIC_TTC_DATA :: #run read_test_file("data/synthetic.ttc");

read_test_file :: (name: string) -> string {
    data, ok := read_entire_file(tprint("%1%2", #filepath, name));
    assert(ok, "can't read tests/%", name);
    return data;
}

open_test_font :: (name: string) -> Font_Face {
    data: string;
    if name == {
        case "NOTO"; return font_noto_sans();
        case "SYNTHETIC"; data = SYNTHETIC_DATA;
        case "SYNTHETIC_KERN"; data = SYNTHETIC_KERN_DATA;
    }
    face, error := open_font(data);
    assert(error.kind == .NONE, "% doesn't open: %", name, error_text(error));
    return face;
}

hex_value :: (c: u8) -> int {
    if c >= #char "0" && c <= #char "9" return c - #char "0";
    return c - #char "a" + 10;
}
